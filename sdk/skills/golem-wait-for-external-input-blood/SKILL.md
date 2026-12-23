---
name: golem-wait-for-external-input-blood
description: "Makes a Blood Golem actor (agent) wait for input from another actor or a person with golem.Promise, golem.PromiseId, golem.complete_json, and deadlines with golem.Timer. Use when the user asks about promises, human approval, human-in-the-loop, waiting for a decision or an event from another actor, or suspending an actor until data arrives, in a Blood Golem project. For a callback URL that an outside service POSTs to, use golem-add-webhook-blood."
---

# Waiting for external input in Blood

A promise is a value that somebody else provides later. The waiting actor survives crashes, and a long wait costs nothing: Golem suspends the actor until the answer comes.

## The rule that prevents a deadlock

Golem 1.6 runs the invocations of one actor strictly one after another. While a method waits for a promise, every other call to the same actor waits in the queue, reading calls too. So:

- Never let a method wait for a promise that another method of the same actor completes. The actor waits forever, or until its deadline.
- Never offer the promise id through a method of the waiting actor. That call also waits in the queue.
- What ends the wait comes from outside: another actor that calls `golem.complete_json`, a stream, a timer, or Golem's API. For a POST from an outside service, load `golem-add-webhook-blood`.

Hand the promise id to the one who completes it before waiting: as an argument of a `trigger` call to another actor, in an HTTP request, or in the log.

## Promise, deadline, and another actor that completes it

<!-- snippet: docs/snippets/host/src/approval.blood#wait -->
```blood
/// Creates a promise, hands its id to the manager, and waits for the decision
/// or the deadline, whichever comes first. A long wait costs nothing: Golem
/// suspends the actor and wakes it up when the answer arrives.
fn ask_for_approval(mut io: golem.Io, expense: str, manager: str, amount: u64, wait_seconds: u64) -> Verdict
    needs { golem.Api }
    fails { golem.Cancelled, golem.RemoteError }
{
    let promise = golem.Promise.new()
    defer golem.Promise.close(move promise)

    // `trigger` does not wait for the manager. The answer comes through the promise.
    let desk = Manager.Client.new(manager)?
    defer Manager.Client.close(move desk)
    desk.review_call(expense, amount, promise.id()).trigger()?

    let answer = promise.start()
    defer golem.PromiseWait.close(move answer)
    let deadline = golem.Timer.after(std.time.seconds(wait_seconds.to_i64()))
    defer golem.Timer.close(move deadline)

    if io.any([answer.op(), deadline.op()])? == 1 { return .NoAnswer }

    let decided = try golem.read_json<Decision>(answer.wait(mut io)?)
    match decided {
        .Ok(d) => if d.approved { .Approved(d.by.clone()) } else { .Rejected(d.by.clone()) },
        .Err(_) => .Rejected("an unreadable answer"),
    }
}
```

<!-- snippet: docs/snippets/host/src/approval.blood#complete -->
```blood
fn decide(mut state: Desk, expense: str, approved: bool) -> bool {
    let done = false
    for r in state.reviews {
        if r.expense == expense {
            // False when the promise was completed already.
            done = golem.complete_json(r.answer, Decision { approved, by: state.name.clone() })
        }
    }
    state.reviews.retain { r => r.expense != expense }
    done
}
```

`golem.PromiseId` implements `std.Json` and can be a method parameter, so the manager keeps it in its state. Use only the name `golem.PromiseId`.

- `golem.Promise.new()`, `promise.id()`, `promise.wait(mut io)` (bytes), `promise.wait_json<T>(mut io)`, `golem.Promise.close`.
- `promise.start()` gives a `golem.PromiseWait` for `io.any` next to a `golem.Timer.after(time)`. Close the wait before the promise; `defer` in that order does it.
- `golem.complete(id, bytes)` and `golem.complete_json(id, value)` answer `false` when the promise was completed before. A promise whose waiter gave up at its deadline can still be completed, and nobody reads it.
- `golem.read_json<T>(bytes)` fails with `golem.BadValue`.

## Trying it

```shell
golem actor invoke 'Expense("taxi-0412")' submit '"grace"' 120 120 &
golem actor invoke 'Manager("grace")' pending
golem actor invoke 'Manager("grace")' decide '"taxi-0412"' true
```

`golem actor simulate-crash` on the waiting actor during the wait changes nothing.

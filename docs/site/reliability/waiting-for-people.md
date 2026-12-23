# Waiting for people

A promise lets an agent wait for something that only the outside world knows: a manager's decision, a payment that clears, a parcel that arrives. The wait survives crashes and costs nothing while it lasts, because Golem suspends the agent and wakes it up when the answer comes.

::: danger The answer must come from outside the agent
Golem 1.6 runs the invocations of one agent strictly one after another. While a method waits for a promise, every other call to the same agent waits in the queue, reading calls too. A method that waits for a promise which another method of the same agent completes waits forever. Let another agent complete the promise, or a webhook, or Golem's API.
:::

## An expense waits for its manager

An expense creates a promise, gives its id to a manager agent, and waits. A person tells the manager what they decided, and the manager completes the promise:

<!-- snippet: docs/snippets/host/src/approval.blood#service -->
```blood
/// An expense that a manager has to approve.
@derive(golem.Agent)
pub service Expense {
    fn new(id: str) -> str

    /// Asks `manager` for approval and waits for it, at most `wait_seconds`.
    fn submit(
        mut cx: golem.Cx<str>,
        manager: str,
        amount: u64,
        wait_seconds: u64,
    ) -> Verdict fails { golem.Cancelled, golem.RemoteError }
}

/// Decides about expenses. A person calls `decide`.
@derive(golem.Agent)
pub service Manager {
    fn new(name: str) -> Desk

    /// Puts an expense on the desk, with the promise that waits for the answer.
    fn review(mut state: Desk, expense: str, amount: u64, answer: golem.PromiseId)

    /// The expenses that wait for a decision.
    fn pending(state: Desk) -> Vec<(str, u64)>

    /// Decides about an expense. Returns false when it does not wait any more.
    fn decide(mut state: Desk, expense: str, approved: bool) -> bool
}
```

The answer is a small JSON value:

<!-- snippet: docs/snippets/host/src/approval.blood#decision -->
```blood
/// What a manager decided about an expense.
@derive(golem.Schema, std.Json, Eq, Show)
pub struct Decision { pub approved: bool, pub by: str }
```

The expense waits for the answer or a deadline, whichever comes first:

<!-- snippet: docs/snippets/host/src/approval.blood#wait -->
```blood
/// Creates a promise, hands its id to the manager, and waits for the decision
/// or the deadline, whichever comes first. A long wait costs nothing: Golem
/// suspends the agent and wakes it up when the answer arrives.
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

The manager keeps the promise id in its state and completes it when the person decides:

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

Submit an expense that waits up to two minutes:

```shell
golem agent invoke 'Expense("taxi-0412")' submit '"grace"' 120 120
```

From a second terminal, look at the manager's desk and decide:

```shell
golem agent invoke 'Manager("grace")' pending
golem agent invoke 'Manager("grace")' decide '"taxi-0412"' true
```

`pending` answers `[["taxi-0412", 120]]`, `decide` answers `true`, and the first terminal gets `{ ok: { tag: "Approved", value: "grace" } }`. A `golem agent simulate-crash 'Expense("taxi-0412")'` during the wait changes nothing: the expense recovers and goes on waiting for the same promise. Without a decision, `submit` answers `{ ok: { tag: "NoAnswer" } }` after its deadline. The promise stays on the manager's desk: a late `decide` still completes it and answers `true`, but nobody reads the answer. Tell the manager when the deadline passes, if that matters.

## What to know about promises

- `golem.Promise.new()` creates a promise. Creating it does not wait; publish `promise.id()` first, then wait.
- `golem.PromiseId` implements `std.Json`, so a state can keep it, and it can be a parameter of a method, as in `Manager.review`.
- `promise.wait(mut io)` answers the bytes, and `wait_json<T>` reads them as JSON. `golem.complete(id, bytes)` and `golem.complete_json(id, value)` complete a promise from any agent, and answer `false` when it was completed before.
- `promise.start()` gives the wait on its own, so that `io.any` can wait for it next to a `golem.Timer`, a call or a stream. Close the wait before the promise; `defer` does this in the right order.
- `golem.Promise.of(id)` waits once more for a promise with a known id.

## Webhooks: an address that takes one POST

A webhook is a promise with a URL. The first POST request to it completes the promise with its body. [Webhooks](../web/webhooks.md) shows a whole integration with an outside service; this section shows only the wait. The agent needs an HTTP mount, and its type has to be part of an HTTP deployment in `golem.yaml`:

<!-- snippet: docs/snippets/host/src/approval.blood#webhook-service -->
```blood
/// Waits for a courier service to report a delivery. A webhook needs the
/// agent to have an HTTP mount.
@derive(golem.Agent)
@golem.Agent(mount: "/parcels/{id}")
pub service Parcel {
    fn new(id: str) -> str

    /// Makes a webhook, waits until the courier posts to it, and returns the body.
    fn track(mut cx: golem.Cx<str>) -> Report fails { golem.Cancelled, Refused }
}
```

<!-- snippet: docs/snippets/host/golem.yaml#http -->
```yaml
httpApi:
  deployments:
    local:
      - subdomain: docs-host
        agents:
          Parcel: {}
```

The agent gives the URL to whoever will post to it. Here it goes to the log:

<!-- snippet: docs/snippets/host/src/approval.blood#webhook -->
```blood
fn wait_for_courier_post(mut io: golem.Io) -> Report
    needs { golem.Api, std.Log }
    fails { golem.Cancelled, Refused }
{
    let hook = golem.Webhook.new() catch {
        golem.agent.host.WebhookError.PermissionDenied => fail Refused { why: "no webhooks allowed" },
        golem.agent.host.WebhookError.InternalError(why) => fail Refused { why: why.clone() },
    }
    defer golem.Webhook.close(move hook)

    // A real agent sends the address to the courier service. Here it goes to
    // the log, which `golem agent invoke` and `golem agent stream` show.
    std.Log.info("waiting for a POST", [.Str("url", hook.url())])

    Report { body: std.text.from_utf8_lossy(hook.wait(mut io)?) }
}
```

`golem agent invoke 'Parcel("p-88")' track` shows the line while it waits:

```text
[INFO    ] [] waiting for a POST url=http://docs-host.localhost:9006/webhooks/parcel/ABxQYXJjZWwoInAtODgiKQAAAAAAAAAIINYCUUvSi_TR49RLn93_B5RExZF55c1PAfv-SjnR9fZB
```

Posting to it ends the wait. Golem answers the POST with 204, and `track` answers `{ ok: { body: "delivered to the door" } }`:

```shell
curl -X POST -d 'delivered to the door' "$URL"
```

Do not offer the URL through another method of the same agent: that call would wait in the queue behind `track`.

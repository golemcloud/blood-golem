---
name: golem-schedule-future-call-blood
description: Schedules a call of another (or the same) Golem actor (agent) for a later time from Blood code, with `client.m_call(..).at(time)` and `golem.Scheduled`, and cancels it before it runs. Use for delayed processing, reminders, timeouts, retries later, or any actor method that should run at a given time in a Blood project.
---

# Calling an actor later, from Blood

`client.m_call(args..).at(time)` asks Golem to make the call at `time`, a `std.time.Timestamp`. It returns at once with a `golem.Scheduled`, a linear handle:

- `golem.Scheduled.close(move s)` gives up the handle. The call stays planned.
- `golem.Scheduled.cancel(move s)` takes the call back, if it has not started yet.
- `s.info()` gives the `golem.CallInfo` with the actor's id and the call's key.

<!-- snippet: docs/snippets/actors/src/stock.blood#later -->
```blood
fn restock_later(mut state: Vec<str>, sku: str, pieces: u32, seconds: u32) -> str fails { golem.RemoteError } {
    let stock = Stock.Client.new(sku)?
    defer Stock.Client.close(move stock)

    let when = std.time.Timestamp { ns: golem.now().ns + seconds.to_i64() * 1000000000 }
    let planned = stock.refill_call(pieces).at(when)?

    // Closing the handle leaves the call in place. `golem.Scheduled.cancel`
    // would take it back.
    let key = planned.info().key
    golem.Scheduled.close(move planned)

    state.push("refill ${sku} at ${std.time.format_rfc3339(when)}")
    key
}
```

## What to get right

- Take the time from `golem.now()`, which Golem records, so that it stays the same in recovery. Add seconds as nanoseconds, as above; `std.time.add(t, d)` does the same but can fail with `std.Overflow`.
- `at` needs no `golem.Io`: a plain `mut state` method can schedule.
- It fails with `golem.RemoteError` when Golem does not take the call, and always for a call with a `golem.Stream` argument. Pass the failure on; do not drop it.
- Do not keep the handle in the state. A scheduled call that may have to be stopped later needs a flag in the state, which the scheduled method checks first (see `golem-recurring-task-blood`).
- Nothing reports the result of the scheduled call, so make the target method safe to run late, or twice.
- The local server started such calls up to about two seconds after their time.

## Calling oneself later

An actor can schedule a call to itself: open a client with its own parameters (`Restocker.Client.new(sku)`) and schedule on it. Since the call only joins the queue, this is no deadlock; waiting for it would be.

## From the command line

`golem actor invoke --trigger --schedule-at <time> ..`: see `golem-schedule-agent-blood`.

## Check it

`golem actor invoke 'Checkout("o2")' restock_later '"rice"' 7 3` returns the key; `golem actor invoke 'Stock("rice")' count 0` shows 10 at once and 17 a few seconds later.

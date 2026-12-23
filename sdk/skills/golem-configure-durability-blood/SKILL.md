---
name: golem-configure-durability-blood
description: "Explains what Golem replays after a crash for a Blood agent, and configures durability: durable steps with golem.durable, ephemeral agents, snapshots, cancellation with golem.Cancelled and Io.shield, and golem.blocking. Use when the user asks about crash recovery, exactly-once side effects, durable or stateless agents, snapshots, persistence, or code that must not run twice in a Blood Golem project."
---

# Durability in Blood agents

Every agent is durable by default. Golem logs each invocation and the result of every host call (clock, random numbers, UUIDs, HTTP, calls to other agents, storage, promises). After a crash it runs the agent's code again from the start or the last snapshot, and answers each logged host call from the log. Nothing needs to be marked for this.

## What models get wrong

- Do not wrap every effect in `golem.durable`. Host calls are already recorded. Use a step to make a group of calls one recorded result that never runs again, to check in recovery that the code took the same way (a different name or effect fails with `golem.BadValue`), or with `commit: true` to wait until the result is stored before an effect that others see.
- The host call that was running at the crash happens again, also inside a step. Send `golem.idempotency_key()` with requests that must not happen twice; the key is recorded and repeats.
- The function of a step returns a `Result` for its failures. A failure that leaves it with `?` stops the agent for good (status `Failed`) until `golem agent revert '<agent>' --number-of-invocations 1`. Only `golem.Cancelled` may leave with `?`.
- A step cannot read or write a `golem.Stream`; the SDK stops the agent.
- A method that waits takes `mut cx: golem.Cx<S>`, lists `golem.Cancelled` in `fails`, and passes it on with `?`. A method with `state: S` cannot list it.
- Golem 1.6 runs the invocations of one agent one after another. No other call of the agent runs while one waits.

## A durable step

<!-- snippet: docs/snippets/host/src/checkout.blood#charge -->
```blood
/// Asks the bank for the money. A real agent would send an HTTP request here.
fn charge(mut io: golem.Io, order: str, cents: u64) -> Result<Receipt, Declined>
    needs { golem.Api, std.Log }
    fails { golem.Cancelled }
{
    golem.sleep(mut io, std.time.millis(20))?
    if cents > 100000 { return .Err(Declined { reason: "over the limit" }) }

    let id = "${order}-${golem.new_uuid()}"
    std.Log.info("charged ${cents} cents", [.Str("receipt", id)])
    .Ok(Receipt { id, cents })
}

/// Charges once. After a crash the agent gets the recorded receipt, and the
/// bank is not asked again.
fn pay_once(mut io: golem.Io, order: str, cents: u64) -> Receipt
    needs { golem.Api, std.Log }
    fails { golem.Cancelled, Declined }
{
    let options = golem.DurableOptions { effect: .WriteRemote, commit: true }

    let answer = golem.durable<u64, Result<Receipt, Declined>>(mut io, "charge", cents, options, { mut io =>
        charge(mut io, order, cents)?
    }) catch {
        // The log holds another step here: the code changed since it was written.
        golem.BadValue { reason } => fail Declined { reason: "cannot recover: ${reason}" },
        _ => ?,
    }

    match answer {
        .Ok(receipt) => receipt.clone(),
        .Err(declined) => fail declined.clone(),
    }
}
```

`effect` is `.ReadLocal`, `.WriteLocal`, `.ReadRemote` or `.WriteRemote` (the default). Catch `golem.BadValue` from `golem.durable` unless the method lists it.

## Cancellation and shields

Waits fail with `golem.Cancelled` when the invocation is cancelled. Work that must finish anyway goes into `io.shield(grace_ms, { mut io => .. })`; its waits keep working for `grace_ms`. The SDK has no `golem.shield`; the method is on `golem.Io`. Golem 1.6.5 never cancels a running invocation: `Pending.cancel` drops only queued calls, and `golem agent interrupt` plus `golem agent resume` continues the same invocation.

## Waiting without `cx`

`golem.blocking { mut io => .. }` lends an `Io` to code that has none, such as a `state: S` method or a library behind a Blood interface. Its waits hold up the agent. Catch `golem.Cancelled` there:

<!-- snippet: docs/snippets/host/src/checkout.blood#blocking -->
```blood
/// A library function with no `Io`. It needs to wait, so `golem.blocking`
/// lends it one. Every other invocation of the agent waits until it is done.
fn price_with_tax(cents: u64) -> u64 needs { golem.Api } fails { golem.Cancelled } {
    golem.blocking { mut io =>
        // Stands in for a lookup of the tax rate.
        golem.sleep(mut io, std.time.millis(10))?
        cents * 108 / 100
    }?
}
```

## Ephemeral agents and snapshots

- `@golem.Agent(ephemeral: true)`: every call gets a fresh agent; nothing is kept.
- `@golem.Agent(snapshot: "every 5")` (also `"default"` or `"every 5m"`): recovery starts from the last snapshot. The state must implement `std.Json`, or set `custom_snapshot: true` and implement `golem.Snapshot`. The oplog still keeps every entry.

## Testing recovery

Use your own agent, never a restart of the shared server:

```shell
golem agent invoke 'Checkout("order-17")' pay 2500 10 &
golem agent simulate-crash 'Checkout("order-17")'
golem agent oplog 'Checkout("order-17")'
```

The invocation finishes after the crash with the same result. `golem agent oplog` shows each step as `START <name>` and `END` with the result.

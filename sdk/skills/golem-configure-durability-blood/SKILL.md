---
name: golem-configure-durability-blood
description: "Explains what Golem replays and repeats after a crash for a Blood actor (agent), and configures durability: durable steps with golem.durable, ephemeral actors, snapshots, cancellation with golem.Cancelled and Io.shield, and golem.blocking. Use when the user asks about crash recovery, exactly-once side effects, durable or stateless actors, snapshots, persistence, or code that must not run twice in a Blood Golem project."
---

# Durability in Blood actors

Every actor is durable by default. Golem logs each invocation and the result of every host call (clock, random numbers, UUIDs, HTTP, calls to other actors, storage, promises). After a crash it runs the actor's code again from the start or the last snapshot, and answers each logged host call from the log. Nothing needs to be marked for this.

## What models get wrong

- A step that has not ended at a crash runs again from its start, for every `effect`: its host calls happen again, also those that had ended. Only a finished step never runs again. Make every remote write in a step safe to repeat.
- Make idempotency keys and ids before the step and pass them in as its input. `golem.new_uuid()` and `golem.idempotency_key()` inside a step give new values in the second attempt, and so does the `idempotency-key` header that Golem adds to HTTP requests.
- Do not wrap every effect in `golem.durable`. Host calls are already recorded. Use a step to make a group of calls one recorded result that never runs again once it has ended, to check in recovery that the code took the same way (a different name or effect fails with `golem.BadValue`), or with `commit: true` to wait until the result is stored before an effect that others see. Outside a step, `golem.commit(replicas)` waits until the whole log so far is stored on that many replicas.
- Outside a step, only the host call that was running at the crash happens again. Send a key made with `golem.idempotency_key()` with requests that must not happen twice; the key is recorded and repeats.
- Map `golem.BadValue` from `golem.durable` to a failure of its own, never to a refusal such as `Declined`: in recovery the step may have done its work already.
- The function of a step returns a `Result` for its failures. A failure that leaves it with `?` stops the actor for good (status `Failed`) until `golem actor revert '<actor>' --number-of-invocations 1`. Only `golem.Cancelled` may leave with `?`.
- A step cannot read or write a `golem.Stream`; the SDK stops the actor.
- A method that waits takes `mut cx: golem.Cx<S>`, lists `golem.Cancelled` in `fails`, and passes it on with `?`. A method with `state: S` cannot list it.
- Golem 1.6 runs the invocations of one actor one after another. No other call of the actor runs while one waits.

## A durable step

<!-- snippet: docs/snippets/host/src/checkout.blood#charge -->
```blood
/// What the bank gets: the amount, and a key that the bank uses to recognize a
/// payment that it has taken already.
@derive(golem.Schema, Eq, Show)
pub struct Charge { pub key: str, pub cents: u64 }

/// Asks the bank for the money. A real actor would send an HTTP request here,
/// with `charge.key` as its idempotency key.
fn charge_card(mut io: golem.Io, order: str, charge: Charge) -> Result<Receipt, Declined>
    needs { golem.Api, std.Log }
    fails { golem.Cancelled }
{
    golem.sleep(mut io, std.time.millis(20))?
    if charge.cents > 100000 { return .Err(Declined { reason: "over the limit" }) }

    let id = "${order}-${charge.key}"
    std.Log.info("charged ${charge.cents} cents", [.Str("receipt", id)])
    .Ok(Receipt { id, cents: charge.cents })
}

/// Charges the card. Once the step has ended, its receipt comes from the log,
/// and the bank is not asked again. A crash before the end runs the step again,
/// so the key is made outside of it: the second attempt sends the same key.
fn pay_once(mut io: golem.Io, order: str, cents: u64) -> Receipt
    needs { golem.Api, std.Log }
    fails { golem.Cancelled, Declined, CannotRecover }
{
    let charge = Charge { key: std.text.show(golem.idempotency_key()), cents }
    let options = golem.DurableOptions { effect: .WriteRemote, commit: true }

    let answer = golem.durable<Charge, Result<Receipt, Declined>>(mut io, "charge", charge, options, { mut io =>
        charge_card(mut io, order, charge)?
    }) catch {
        // The log holds another step here: the code changed since it was
        // written. The bank may have the money already, so this is no `Declined`.
        golem.BadValue { reason } => fail CannotRecover { why: reason.clone() },
        _ => ?,
    }

    match answer {
        .Ok(receipt) => receipt.clone(),
        .Err(declined) => fail declined.clone(),
    }
}
```

`effect` is `.ReadLocal`, `.WriteLocal`, `.ReadRemote` or `.WriteRemote` (the default); it is recorded, and does not change what a crash repeats.

## Cancellation and shields

Waits fail with `golem.Cancelled` when the invocation is cancelled. Work that must finish anyway goes into `io.shield(grace_ms, { mut io => .. })`; its waits keep working for `grace_ms`. The SDK has no `golem.shield`; the method is on `golem.Io`. Golem 1.6.5 never cancels a running invocation: `Pending.cancel` drops only queued calls, and `golem actor interrupt` plus `golem actor resume` continues the same invocation.

## Waiting without `cx`

`golem.blocking { mut io => .. }` lends an `Io` to code that has none, such as a `state: S` method or a library behind a Blood interface. Its waits hold up the actor. Catch `golem.Cancelled` there:

<!-- snippet: docs/snippets/host/src/checkout.blood#blocking -->
```blood
/// A library function with no `Io`. It needs to wait, so `golem.blocking`
/// lends it one. Every other invocation of the actor waits until it is done.
fn price_with_tax(cents: u64) -> u64 needs { golem.Api } fails { golem.Cancelled } {
    golem.blocking { mut io =>
        // Stands in for a lookup of the tax rate.
        golem.sleep(mut io, std.time.millis(10))?
        cents * 108 / 100
    }?
}
```

## Ephemeral actors and snapshots

- `@golem.Actor(ephemeral: true)`: every call gets a fresh actor; nothing is kept.
- `@golem.Actor(snapshot: "every 5")` (also `"default"` or `"every 5m"`): recovery starts from the last snapshot. The state must implement `std.Json`, or set `custom_snapshot: true` and implement `golem.Snapshot`. The oplog still keeps every entry. An actor that changes its files needs filesystem snapshots on the server for snapshots and updates by snapshot.

## Testing recovery

Use your own actor, never a restart of the shared server:

```shell
golem actor invoke 'Checkout("order-17")' pay 2500 10 &
golem actor simulate-crash 'Checkout("order-17")'
golem actor oplog 'Checkout("order-17")'
```

A crash after the step finishes the invocation with the same receipt. A crash inside the step runs it again with the same key. `golem actor oplog` shows each step as `START <name>` and `END` with the result.

# Durability

Every actor is durable: Golem writes down what the actor does, and after a crash it brings the actor back to the same point with the same state. Ordinary code gets this without any extra work. Durable steps, `Io.shield` and `golem.blocking` are there for the few places where you need more control.

## A finished durable step does not run again

A checkout charges a card. The charge is a durable step: once it has ended, Golem has its receipt in the log, and after a crash the actor gets that receipt instead of asking the bank again. A crash before the end runs the whole step again, so the step sends the bank a key that stays the same in every attempt.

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

The method waits after the charge, so that you can crash the actor in the middle:

<!-- snippet: docs/snippets/host/src/checkout.blood#pay -->
```blood
fn pay(
    mut cx: golem.Cx<Basket>,
    cents: u64,
    pause_seconds: u64,
) -> Receipt fails { golem.Cancelled, Declined, CannotRecover } {
    let order = cx.with_state { mut s => s.order.clone() }
    let receipt = pay_once(mut cx.io, order, cents)?

    // Crash the actor during this pause: the answer has the same receipt.
    golem.sleep(mut cx.io, std.time.seconds(pause_seconds.to_i64()))?

    cx.with_state { mut s => s.receipts.push(receipt.id.clone()) }
    receipt
}
```

Start a payment with a pause of 10 seconds, and crash the actor from a second terminal while it waits:

```shell
golem actor invoke 'Checkout("order-17")' pay 2500 10
golem actor simulate-crash 'Checkout("order-17")'
```

The crash came after the step had ended. The invocation still finishes, its answer has the receipt that the log line shows, and the bank was asked once:

```text
[INFO    ] [] charged 2500 cents receipt=order-17-d1d1a2a1-3bdc-5c4b-b06d-1281b236a27a
{ ok: { id: "order-17-d1d1a2a1-3bdc-5c4b-b06d-1281b236a27a", cents: 2500 } }
```

## Golem replays the actor's code, not its effects

Golem keeps a log of each actor, the oplog. It holds every invocation with its arguments, and the result of every call that the actor makes to its host: the clock, random numbers and UUIDs, HTTP requests, calls to other actors, storage, promises.

After a crash, Golem starts the actor again and runs its code from the start, or from the last snapshot. Each host call that is in the log gets its recorded result at once and does not happen again. So the actor ends up in the same state, with the same random numbers, and it writes no log line twice.

A host call that was running at the moment of the crash has no result in the log, so Golem makes it again. An HTTP request can therefore reach a server twice. Make every remote write safe to repeat: send a key that the server uses to recognize a request it has seen. `golem.idempotency_key()` makes one, and Golem records it, so code that runs again after a crash gets the same key, as long as the key was made outside an unfinished durable step (see below).

`golem actor oplog 'Checkout("order-17")'` shows the log. The step of the example is a `START charge` entry, the host calls inside it, and an `END` with the result.

## What a durable step is for

Most code needs no durable steps, because Golem records every host call anyway. A step with `golem.durable` adds these things:

- It turns several host calls into one recorded result. Once the step has ended, its function never runs again for this actor, not even when its code changes.
- It has a name, and the input shows up in the oplog. In recovery, Golem checks that the log has a step with the same name and effect at this place. When the code took another way since the log was written, the step fails with `golem.BadValue`. Map it to a failure of its own, such as `CannotRecover`: the step may have done its work before, so the caller must not treat it as a refusal.
- `commit: true` waits until the result is stored safely before the actor goes on. Use it before an effect that others can see.
- `effect` says what the step does: `.ReadLocal`, `.WriteLocal`, `.ReadRemote`, or `.WriteRemote`, which is the default. Golem keeps it in the log. It does not change what a crash repeats.

## A crash inside a step runs the whole step again

A step that has not ended when the actor crashes starts over from the beginning. The host calls that it had made happen again, also those that had ended: they are not answered from the log. This is the same for every `effect`. A step with two requests to a server, A and B, a pause between them, and a crash during the pause, sent A, A, B. A crash while B ran sent A, B, A, B.

The values that the step makes for itself are new in the second attempt: a UUID from `golem.new_uuid()`, a key from `golem.idempotency_key()`, and the `idempotency-key` header that Golem adds to its HTTP requests all changed. So make the keys before the step and pass them in, as `pay_once` does with `charge.key`. The server can then recognize the second attempt.

This is why a step suits work that is safe to repeat: reads, writes with a key that the other side checks, or a group of calls that should be recorded as one.

## A step reports failures as results

Let the function of a step return a `Result`, as `charge` does. Golem records the `.Err` like any other result, and the actor goes on.

A failure that leaves the function with `?` cannot be recorded. The SDK then stops the actor for good, with this line in its log:

```text
[ERROR] [golem] the durable step `brittle` failed without a result, so the actor stops. Let the step return a `Result`
```

The actor stays `Failed` until you take back the invocation with `golem actor revert '<actor>' --number-of-invocations 1`. Only `golem.Cancelled` may leave a step with `?`.

A step cannot read or write a `golem.Stream`. Trying stops the actor, because Golem would repeat the stream operations while a finished step does not run again.

## Cancellation: `golem.Cancelled` and `Io.shield`

Every wait can fail with `golem.Cancelled`: `golem.sleep`, a call to another actor, a promise, the cache. A method that waits takes `mut cx: golem.Cx<S>`, lists `golem.Cancelled` among its failures, and passes it on with `?`. The SDK refuses a waiting method that does not list it.

When something has to happen even after a cancellation, run it inside `io.shield(grace_ms, ..)`. Waits inside the shield keep working for at most `grace_ms` after the cancellation:

<!-- snippet: docs/snippets/host/src/checkout.blood#shield -->
```blood
/// Waits for the courier. Whatever happens, the warehouse hears how it ended:
/// the shield lets that last call run even when the invocation is cancelled.
fn wait_for_courier(mut io: golem.Io, wait_seconds: u64) -> str
    needs { golem.Api, std.Log }
    fails { golem.Cancelled }
{
    let ended = try {
        golem.sleep(mut io, std.time.seconds(wait_seconds.to_i64()))?
        "handed over"
    } catch {
        golem.Cancelled {} => "cancelled",
    }

    io.shield(5000, { mut io =>
        // Stands in for a call to the warehouse.
        golem.sleep(mut io, std.time.millis(1))?
        std.Log.info("told the warehouse", [.Str("ended", ended)])
    })?

    if ended == "cancelled" { fail golem.Cancelled {} }
    ended
}
```

Sagas use a shield of 30 seconds to take back their steps. See [Sagas](./sagas.md).

::: warning Golem 1.6.5 does not cancel a running invocation
`Pending.cancel` only drops a call that still waits for its turn. `golem actor interrupt` is no cancellation either: the call that started the invocation gets an error, but the invocation goes on after `golem actor resume` and finishes normally. The code above was tested for the normal path. Write cancellation handling anyway, so that the actor is ready for a Golem that cancels.
:::

## Waiting without `cx`: `golem.blocking`

Only a method with `mut cx: golem.Cx<S>` has `cx.io`, the permission to wait. Code without it, such as a method that takes `state: S` or a library behind one of Blood's interfaces, can borrow one from `golem.blocking`:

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

Its waits hold up the whole actor. In Golem 1.6 every wait does that anyway, because the invocations of an actor run one after another. Prefer `cx.io` where you have it, so the code keeps working when Golem overlaps invocations.

A method without `cx` cannot list `golem.Cancelled`, so it has to catch it:

<!-- snippet: docs/snippets/host/src/checkout.blood#quote -->
```blood
fn quote(state: Basket, cents: u64) -> u64 {
    // A method without `cx` cannot pass `golem.Cancelled` on.
    price_with_tax(cents) catch { golem.Cancelled {} => 0 }
}
```

## Durable, ephemeral, or durable with snapshots

An actor is durable unless it says otherwise. An ephemeral actor keeps nothing between calls: each call gets a fresh actor.

<!-- snippet: docs/snippets/host/src/converter.blood#ephemeral -->
```blood
/// Converts prices. It keeps nothing between calls: each call gets a fresh
/// actor, so `calls` is always 1.
@derive(golem.Actor)
@golem.Actor(ephemeral: true)
pub service Converter {
    fn new() -> u32

    /// The price in another currency, and how many calls this actor has seen.
    fn convert(mut state: u32, cents: u64, rate_percent: u64) -> (u64, u32)
}
```

`golem actor invoke 'Converter()' convert 1000 92` answers `[920, 1]` every time.

A durable actor whose log grows long can ask for snapshots. Recovery then starts from the last snapshot instead of the first entry. The state has to implement `std.Json`, or the actor sets `custom_snapshot: true` and implements `golem.Snapshot`. `snapshot` takes `"default"`, `"every 5"` invocations, or a time such as `"every 5m"`:

<!-- snippet: docs/snippets/host/src/ledger.blood#snapshot -->
```blood
/// Keeps the balance of an account. Golem saves a snapshot of the state, as
/// JSON, after every 5 invocations, and a recovery starts from the last one.
@derive(golem.Actor)
@golem.Actor(snapshot: "every 5")
pub service Ledger {
    fn new(account: str) -> u64

    /// Adds to the balance and writes it to the log.
    fn deposit(mut state: u64, cents: u64) -> u64
    fn balance(state: u64) -> u64

    /// Adds to the balance, and answers only when the log holds it safely.
    fn deposit_safely(mut state: u64, cents: u64) -> u64

    /// Copies this actor. Both copies go on from here, each with its own answer.
    fn branch(mut state: u64) -> str fails { Refused }
}
```

Snapshots shorten recovery. The oplog still keeps every entry.

An actor that changes its files needs filesystem snapshots on the server for snapshots and for updates by snapshot. See [State and updates](../actors/state-and-updates.md).

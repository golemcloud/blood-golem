---
name: golem-call-another-agent-blood
description: Calls a method of another actor (agent) from a Blood Golem actor and waits for its result, with the generated `T.Client`, and handles `golem.RemoteError` and the callee's failures. Use when the user asks about actor-to-actor calls, RPC, calling a remote actor, using one actor from another, or a deadlock between actors in a Blood project.
---

# Calling another actor in Blood

`@derive(golem.Actor)` on a service `T` writes `T.Client`, a handle to one actor of that type. `T.Client.new(params..)` opens the actor with these parameters of `new`; it creates nothing, the actor comes to life with its first call. For each method `m`, `client.m(mut io, args..)` sends the call and waits for the result.

<!-- snippet: docs/snippets/actors/src/stock.blood#plain-call -->
```blood
fn reserve(
    mut cx: golem.Cx<Vec<str>>,
    sku: str,
    pieces: u32,
) -> u32 fails { golem.Cancelled, golem.RemoteError, OutOfStock } {
    // A client is a handle: whoever opens it closes it.
    let stock = Stock.Client.new(sku)?
    defer Stock.Client.close(move stock)

    // Sends the call and waits for its result. `OutOfStock` from the stock
    // becomes a failure of this method.
    let left = stock.take(mut cx.io, pieces)?

    cx.with_state { mut log => log.push("${pieces} ${sku}") }
    left
}
```

## What to get right

- Waiting needs `golem.Io`, so the calling method takes `mut cx: golem.Cx<S>` and passes `mut cx.io`. It lists `golem.Cancelled` and `golem.RemoteError` after `fails`, and also every failure of the callee's method that it passes on with `?`.
- The client is linear: close it with `defer T.Client.close(move c)` right after opening it.
- `golem.RemoteError` says why no result came: `NotFound`, `Denied`, `Refused` (unknown method, bad arguments, an id of another type), `NotStarted` or `Internal` (its `new` failed; Golem 1.6 mostly reports `Internal`, with the failure in the text), `Protocol`, `Unexpected`. It is a `golem.Schema` type, so a method can pass it on to its own caller.
- A failure of the callee's method arrives as itself: `stock.take(..)?` fails with `OutOfStock`. To decide instead, catch it: `try { .. } catch { golem.Cancelled {} => fail golem.Cancelled {}, OutOfStock { left } => .., _ => .. }`. Keep the `golem.Cancelled` arm first, so that a cancelled call stays cancelled.
- Options: `T.Client.new_call(golem.NewOptions.new().set("sender", s), params..)` for settings, `.phantom(id)` for a phantom (`golem-multi-instance-agent-blood`). `T.Client.bind("Stock(\"tea\")")` opens an actor by its id.

## Calls of one actor run one after another

Golem 1.6 runs the calls of an actor one at a time; a call waits while the actor is busy, also with a call of its own. So:

- Never let A wait for B while B waits for A, and never let an actor wait for a call to itself: both deadlock. Break such a cycle with `trigger` (see `golem-fire-and-forget-blood`).
- A method that waits for a slow actor keeps its own actor busy for as long.

## More

- Several calls at once, timeouts and `Pending.cancel`: `golem-parallel-workers-blood`.
- Without waiting: `golem-fire-and-forget-blood`; later: `golem-schedule-future-call-blood`.
- An actor of another component or language: write a service with the methods you need, derive `golem.Actor` with `@golem.Actor(name: "Stock")`, and use only its client (`golem-agent-reflection-blood`).

## Check it

```shell
golem actor invoke 'Checkout("o1")' reserve '"tea"' 3
golem actor invoke 'Checkout("o1")' reserve '"tea"' 30
```

The first prints `{ ok: 7 }`, the second `{ error: { tag: "OutOfStock", value: { left: 7 } } }`.

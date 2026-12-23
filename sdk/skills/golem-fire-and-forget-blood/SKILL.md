---
name: golem-fire-and-forget-blood
description: Sends a call to another Golem actor (agent) from Blood code without waiting for its result, with `client.m_call(..).trigger()`. Use when the user asks for fire-and-forget calls, background work on another actor, notifying actors of events, enqueuing work, or breaking a cycle of actors that wait for each other in a Blood project.
---

# Calls that nobody waits for, in Blood

For every method `m`, the generated client has `m_call(args..)`, which prepares a call, a `golem.Invocation`. `trigger()` sends it and returns at once with a `golem.CallInfo`: `actor` is the called actor's id, and `key` the idempotency key of the call. Golem queues the call and runs it later; its result and failures reach nobody.

<!-- snippet: docs/snippets/actors/src/stock.blood#trigger -->
```blood
// A method needs no `golem.Cx` to trigger a call, because it does not wait.
fn restock(mut state: Vec<str>, sku: str, pieces: u32) -> str fails { golem.RemoteError } {
    let stock = Stock.Client.new(sku)?
    defer Stock.Client.close(move stock)

    let sent = stock.refill_call(pieces).trigger()?
    state.push("refill ${sku}")
    sent.key
}
```

- `trigger` needs no `golem.Io`, so a plain `mut state` method can use it. It fails only with `golem.RemoteError`, when Golem does not take the call.
- An `Invocation` is linear and must be made exactly once: with `start` (wait later, `golem-parallel-workers-blood`), `trigger`, or `at` (later, `golem-schedule-future-call-blood`). Writing `stock.refill_call(5)` and dropping it does not compile.

## Breaking cycles

Golem 1.6 runs the calls of an actor one after another. If actor A waits for B and B then waits for A, both wait forever. Let one side trigger instead: B triggers its answer to A, or hands A a `golem.Promise` id to complete (see `golem-parallel-workers-blood`).

## On the command line

`golem actor invoke --trigger` does the same: see `golem-trigger-agent-blood`.

## Check it

```shell
golem actor invoke 'Checkout("o1")' restock '"tea"' 5
golem actor invoke 'Checkout("o1")' log
```

The first prints the key of the triggered call, such as `{ ok: "4e6b67b0-1040-5984-935a-e3dc34e05157" }`, and the stock grows by 5 shortly after.

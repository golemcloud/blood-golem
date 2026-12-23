# Calling other actors

Actors call each other through typed clients that the SDK writes for every actor type. A call can wait for its result, run next to others, be cancelled, or be sent without waiting, and Golem makes it durable: after a crash the caller gets the same result again instead of calling twice.

## A plain call waits for the result

<!-- snippet: docs/snippets/actors/src/stock.blood#stock -->
```blood
/// Not enough pieces are left.
@derive(golem.Schema, Eq, Show)
pub struct OutOfStock { pub left: u32 }

/// The stock of one product: `Stock("tea")`. Its state is the number of pieces.
@derive(golem.Actor)
pub service Stock {
    fn new(sku: str) -> u32

    /// Takes pieces out, and returns how many are left.
    fn take(mut state: u32, pieces: u32) -> u32 fails { OutOfStock }

    /// Puts pieces back, and returns how many there are.
    fn refill(mut state: u32, pieces: u32) -> u32

    /// Counts the pieces by hand, which takes `seconds`.
    fn count(mut cx: golem.Cx<u32>, seconds: u32) -> u32 fails { golem.Cancelled }
}
```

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

`@derive(golem.Actor)` on `Stock` writes `Stock.Client`. `Stock.Client.new(sku)` opens the actor with these parameters of `new`; it creates nothing, the actor comes to life with its first call. `stock.take(mut cx.io, pieces)` sends the call and waits. A method that waits takes `mut cx: golem.Cx<S>`, and it lists `golem.Cancelled` and `golem.RemoteError` among its failures.

```shell
golem actor invoke 'Checkout("o1")' reserve '"tea"' 3
```

This prints `{ ok: 7 }`. With 30 pieces it prints `{ error: { tag: "OutOfStock", value: { left: 7 } } }`: the stock's failure became a failure of `reserve`.

## A client is a handle

`Stock.Client` is linear, like every handle of the SDK: the code that opens it closes it, with `defer Stock.Client.close(move stock)` right after opening. The client also offers:

- `Stock.Client.new_call(options, params..)`, with `golem.NewOptions`: `.phantom(id)` for a [phantom](./instances.md#phantoms-share-their-parameters), `.set("path", value)` for a [setting](./configuration.md#values-come-from-three-places) of a new actor.
- `Stock.Client.bind(id)` and `bind_call(options, id)`, for an actor known by its id, such as `Stock("tea")`.
- For each method `m`, `m(mut io, args..)` that waits for the result, and `m_call(args..)` that prepares a call for `start`, `trigger` or `at`.

## `RemoteError` says why no result came

A call that cannot deliver a result fails with `golem.RemoteError`:

- `NotFound`, `Denied`: there is no such actor, or the caller may not call it.
- `Refused`: the actor does not know the method or refused its arguments, or `bind` got an id of another type.
- `NotStarted`: the actor's `new` failed. Golem 1.6 reports most of these as `Internal`, with the failure in the text.
- `Internal`, `Protocol`: something went wrong in Golem, such as a call to an actor that stopped after a failed call.
- `Unexpected`: the answer does not have the expected type.

`golem.RemoteError` is a `golem.Schema` type, so a method may pass it on to its own caller, as `reserve` does. To decide instead, catch it, and keep `golem.Cancelled` passing through:

<!-- snippet: docs/snippets/actors/src/restocker.blood#tick -->
```blood
fn tick(mut cx: golem.Cx<Watch>, round: u64) fails { golem.Cancelled, golem.RemoteError } {
    let (sku, current) = cx.with_state { mut w => (w.sku.clone(), w.running && w.round == round) }
    if !current { return }

    // The work. A failure to reach the stock counts, and makes the next pause longer.
    let reached = try { refill_if_low(mut cx.io, sku)? } catch {
        golem.Cancelled {} => {
            cx.with_state { mut w => w.running = false }
            fail golem.Cancelled {}
        },
        _ => false,
    }

    let next = cx.with_state { mut w =>
        w.checks = w.checks + 1
        w.failures = if reached { 0 } else { w.failures + 1 }
        pause(w.every, w.failures)
    }

    // Without the next tick the chain ends, so the state has to say so.
    let planned = try plan_tick(sku, round, next)
    if planned is .Err(e) {
        cx.with_state { mut w => w.running = false }
        fail e
    }
}
```

## Calls of one actor run one after another

Golem 1.6 runs the calls of one actor one at a time. While `reserve` waits for the stock, a second call to the same checkout waits in the queue. This has two consequences:

- A cycle deadlocks. If actor A waits for B, and B then calls A and waits, neither ever answers. The same holds for an actor that waits for a call to itself. Break the cycle with `trigger`, below, or with a promise that the other side completes.
- A slow callee keeps its caller busy. An actor that waits for a 5-second call can take no other call for 5 seconds.

## Several calls can run at once

Inside one call, an actor can have many calls running and wait for them together. `m_call(..).start()` sends a call and returns a `golem.Pending` at once:

<!-- snippet: docs/snippets/actors/src/stock.blood#parallel -->
```blood
fn reserve_all(
    mut cx: golem.Cx<Vec<str>>,
    skus: Vec<str>,
    pieces: u32,
) -> Vec<str> fails { golem.Cancelled, golem.RemoteError } {
    let stocks: Vec<Stock.Client> = Vec.new_linear<Stock.Client>()
    defer Vec.drain_with(move stocks) { move s => Stock.Client.close(move s) }
    for sku in skus { stocks.push_linear(Stock.Client.new(sku)?) }

    // `start` sends a call and returns at once, so all of them run together.
    let calls: Vec<golem.Pending<Result<u32, OutOfStock>>> = Vec.new_linear<golem.Pending<Result<u32, OutOfStock>>>()
    defer Vec.drain_with(move calls) { move p => golem.Pending.close(move p) }
    for s in stocks { calls.push_linear(s.take_call(pieces).start()) }

    // A started call answers with a `Result` when the method can fail.
    let out: Vec<str> = []
    for i in 0..calls.len() {
        match calls[i].wait(mut cx.io)? {
            .Ok(left) => out.push("${skus[i]}: ${left} left"),
            .Err(e) => out.push("${skus[i]}: only ${e.left}"),
        }
    }
    out
}
```

- `pending.wait(mut cx.io)` waits for one result, which can be taken once. The order of waiting does not matter.
- When the method can fail, a started call answers with a `Result`: `Result<u32, OutOfStock>` here. With several kinds of failure it is `Result<T, golem.OneOf2<A, B>>` and so on, in the order of their names.
- Vectors of linear values are made with `Vec.new_linear`, filled with `push_linear`, and closed with `Vec.drain_with`. Put the `defer` before the loop, so that a `?` in the loop cannot leave them open.

```shell
golem actor invoke 'Checkout("o1")' reserve_all '["tea", "jam", "milk"]' 4
```

prints `{ ok: ["tea: 3 left", "jam: 6 left", "milk: 6 left"] }`.

## Waiting can end with a timer, and calls can be cancelled

`cx.io.any([..])` waits for the first of several operations and returns its place in the list. A `golem.Timer` is such an operation, so a call can have a time limit:

<!-- snippet: docs/snippets/actors/src/stock.blood#cancel -->
```blood
fn count_within(
    mut cx: golem.Cx<Vec<str>>,
    sku: str,
    limit: u32,
) -> Option<u32> fails { golem.Cancelled, golem.RemoteError } {
    let stock = Stock.Client.new(sku)?
    defer Stock.Client.close(move stock)

    let counting = stock.count_call(5).start()
    defer golem.Pending.close(move counting)
    let timer = golem.Timer.after(std.time.seconds(limit.to_i64()))
    defer golem.Timer.close(move timer)

    // Waits for whichever comes first, and returns its place in the list.
    if cx.io.any([counting.op(), timer.op()])? == 1 {
        // Too late. A call that already runs goes on all the same.
        counting.cancel()
        return .None
    }
    .Some(counting.wait(mut cx.io)?)
}
```

`pending.cancel()` asks Golem to drop the call. A call that still waits for its turn does not happen; one that already runs goes on. A `wait` after `cancel` fails, mostly with `RemoteError.Protocol("Invocation cancelled")`, so it does not tell which of the two happened; ask the other actor if that matters. Since the stock runs one call at a time, a cancelled count that had started still delays the next call to that stock: `count_within` with 8 seconds right after one with 1 second gave `.None`, because the first count was still running.

## A trigger sends a call without waiting

`m_call(..).trigger()` puts the call into the other actor's queue and returns at once, with a `golem.CallInfo`. It needs no `golem.Io`, so a method with `mut state` can trigger:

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

The result of a triggered call reaches nobody. `trigger` fails only when Golem does not take the call. On the command line, `golem actor invoke --trigger` does the same.

## A fork copies the actor

`golem.fork()` copies the running actor with its state. Both copies go on from the same point: the original gets `.Original(id)`, the copy `.Copy(id)`, where `id` is the copy's phantom id. They share nothing afterwards, so the copy reports through a `golem.Promise` made before the fork:

<!-- snippet: docs/snippets/actors/src/batch.blood#fork -->
```blood
/// Adds up a long list of numbers: `Batch("june")`.
@derive(golem.Actor)
pub service Batch {
    fn new(name: str) -> Vec<u64>

    /// Adds numbers to the list, and returns how many there are.
    fn load(mut state: Vec<u64>, numbers: Vec<u64>) -> u64

    /// The sum of all numbers. A copy of this actor adds up the second half.
    fn sum(mut cx: golem.Cx<Vec<u64>>) -> u64 fails { golem.Cancelled, golem.RemoteError }
}

pub layer Batch.Live: Batch needs { golem.Api } {
    fn new(name: str) -> Vec<u64> { [] }

    fn load(mut state: Vec<u64>, numbers: Vec<u64>) -> u64 {
        for n in numbers { state.push(n) }
        state.len()
    }

    fn sum(mut cx: golem.Cx<Vec<u64>>) -> u64 fails { golem.Cancelled, golem.RemoteError } {
        let numbers = cx.with_state { mut s => s.clone() }
        let half = numbers.len() / 2

        // The copy tells the original its result through a promise. Both copies
        // know its id, a `golem.PromiseId`.
        let promise = golem.Promise.new()
        defer golem.Promise.close(move promise)
        let id: golem.PromiseId = promise.id()

        let which = golem.fork() catch { _ => fail golem.RemoteError.Internal("Golem cannot fork this actor") }
        match which {
            // The copy is a phantom of its own, which goes on from here.
            .Copy(_) => {
                let _ = golem.complete_json(id, add_up(numbers.slice(half, numbers.len())))
                0
            },
            .Original(_) => {
                let first = add_up(numbers.slice(0, half))
                let second: u64 = promise.wait_json<u64>(mut cx.io) catch {
                    golem.BadValue { reason } => fail golem.RemoteError.Unexpected(reason),
                    _ => ?,
                }
                first + second
            },
        }
    }
}
```

After `load` with the numbers 1 to 10, `sum` answers `55`, and `golem actor list` shows two `Batch("june")` actors: the original and its copy. Only the original's result reaches the caller. Fork when the work needs the current state; otherwise call other actors.

## Each call has an idempotency key

Golem gives every call a key and runs a call with the same key once. A `golem.CallInfo` has the called actor's id in `actor` and the call's key in `key`, for `trigger`, for `at`, and from `pending.info()`. Calls between actors are durable: after a crash, Golem replays the caller and hands it the recorded result instead of calling again.

On the command line, `-i KEY` sets the key, so repeating a command is safe:

```shell
golem actor invoke -i refill-oil-1 'Stock("oil")' refill 100
golem actor invoke -i refill-oil-1 'Stock("oil")' refill 100
```

Both print `116`; the second only returns the first result. For services outside Golem, `golem.idempotency_key()` makes a key that stays the same when Golem repeats the code after a crash.

## An actor of another component needs a typed view

The client of an actor type exists where its service is compiled. For an actor in another component or language, declare the methods you need and use only the client: see [Reflection](./reflection.md#a-service-of-your-own-describes-a-foreign-actor).

---
name: golem-parallel-workers-blood
description: Fans work out to several Golem actors (agents) at the same time from Blood code and collects the results, with started calls (`m_call(..).start()` and `golem.Pending`), timeouts with `cx.io.any`, cancelling, promises, and `golem.fork()`. Use when the user asks for parallel execution, fan-out and fan-in, worker actors, timeouts on calls, splitting work, or forking an actor in a Blood project.
---

# Parallel work in Blood

One actor runs one call at a time, and Blood code in it runs on one thread. Work runs in parallel when it runs in several actors. Inside one call, the actor can have many calls to other actors running at once and wait for them together. There is no `join` library to add: started calls do it.

## Fan out, fan in

`client.m_call(args..).start()` sends a call and returns a `golem.Pending<T>` at once. `pending.wait(mut cx.io)?` waits for it; the order of waiting does not matter. When the method declares failures, `T` is a `Result`: one failure type `E` gives `Result<R, E>`, several give `Result<R, golem.OneOf2<A, B>>` and so on, in the order of their names.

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

- Clients and pending calls are linear. A `Vec` of them is made with `Vec.new_linear<..>()`, filled with `push_linear`, and closed with `defer Vec.drain_with(move v) { move x => .. }`. Put the `defer` right after creating the vector, before a `?` can leave the method.
- One failing worker does not stop the others: each `Result` says how its call went. `golem.RemoteError` still fails `wait`.
- Workers stay after the work. Delete them with `golem actor delete` if their state is not needed.

## Timeouts and cancelling

`cx.io.any([..])` waits until the first of several operations is ready and returns its place. `golem.Timer.after(d)` is one such operation:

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

`pending.cancel()` asks Golem to drop the call. A call that still waits for its turn does not happen then; one that already runs goes on. After `cancel`, `wait` fails, mostly with `RemoteError.Protocol("Invocation cancelled")`, so it does not tell which. Measured: after giving up on a 5-second `count`, the next call to the same stock waited for it.

## Fork

`golem.fork()` copies the running actor, state included. Both copies go on from there: the original gets `.Original(id)`, the copy `.Copy(id)`, a phantom with the id. They share nothing afterwards, so the copy reports back through a `golem.Promise`, created before the fork:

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

- `golem.fork()` fails with `golem.api.host.AgentOperationError`, which is no `golem.Schema` type: map it to a failure of your own.
- The promise is linear; `defer golem.Promise.close(move p)` in both copies. `golem.complete_json(id, value)` completes it; the value needs `std.Json`.
- Only the original's result reaches the caller. The copy stays as a phantom actor.
- Fork when the workers need the current state; call other actors when the work is independent.

## Check it

`golem actor invoke 'Checkout("o1")' reserve_all '["tea", "jam", "milk"]' 4` prints `{ ok: ["tea: 3 left", "jam: 6 left", "milk: 6 left"] }`. After `golem actor invoke 'Batch("june")' load '[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]'`, `sum` prints `{ ok: 55 }`, and `golem actor list` shows two `Batch("june")` actors.

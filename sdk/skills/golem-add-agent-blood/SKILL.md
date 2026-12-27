---
name: golem-add-agent-blood
description: Adds a new actor (agent) type to a Golem application written in Blood, with the Blood SDK `golem`. Use when the user asks to create, add or define an actor, a durable service, actor methods or actor state in a Blood Golem project, or when Blood code with `@derive(golem.Actor)` does not compile. Read it before writing any actor code, because Blood looks like Rust but is not.
---

# Adding an actor in Blood

An actor type is a Blood `service` with `@derive(golem.Actor)`. Its implementation is a `layer`, the component's `App` layer serves it, and `golem.yaml` lists it. Run `blood guide` once before you write Blood; do not guess its syntax.

## Mistakes that come from writing Rust

- There is no `impl Trait for Struct` and no `self`. The state is a plain value that each method takes as its first parameter: `state: S` reads it, `mut state: S` changes it, `mut cx: golem.Cx<S>` can wait.
- Failures are not `Result` returns. Write `-> T fails { E1, E2 }` and `fail E1 { .. }`; `?` passes a failure on. Each failure type derives `golem.Schema`; at most 5 kinds per method.
- There is no `async`/`.await`. A method that waits takes `mut cx: golem.Cx<S>`, passes `mut cx.io` to whatever waits, and must list `golem.Cancelled` after `fails`. Otherwise the deriver says: `a method that can wait can be cancelled: add fails { golem.Cancelled }`.
- `std.time.sleep` blocks the whole actor. Use `golem.sleep(mut cx.io, d)?`.
- Paths use dots (`golem.Cx`, `.Some(x)`), `let` is mutable (`let mut` is an error), text is `str` with `"${x}"`, attributes are `@derive(..)`, and the last expression is the result.
- Clients, pending calls and promises are linear handles. Close each one: `defer Stock.Client.close(move s)`.
- A declared failure is an ordinary answer: changes to `mut state` made before `fail` stay. Check first, change afterwards.
- `assert` or a trap fails the invocation, and Golem then refuses every further call to that actor until somebody takes the failed call back with `golem actor revert '<id>' --number-of-invocations 1`. Refuse bad input with `fail`.
- `try f()` gives a `Result` only for one kind of failure; with two or more write `let x: Option<T> = try f()`.
- Blood 0.0.25 refuses `cx.with_state { .. }` directly in a layer method whose result is exactly `str`, with `unsupported closure: a closure or function can be stored or returned only as ..`. Move the body into a function with `needs { golem.Api }`, or return a struct.
- Methods may not be called `close`, `bind` or `copy`: the client uses those names.

## Golem 1.6 runs one call of an actor at a time

While a method waits (sleep, remote call, promise), every other call to the same actor stays queued until it ends. Only a cached answer of a `@golem.read_only` method comes back at once. So a method must never wait for something that another method of the same actor provides: that is a deadlock. What ends a wait comes from outside: a timer, another actor, a promise completed through Golem's API, a webhook. Inside one call, several waits can run at once (started calls, `cx.io.any`). `cx.with_state` exists because Golem 2.0 will overlap calls; code that uses it stays right then.

## The interface

<!-- snippet: docs/snippets/actors/src/cart.blood#state -->
```blood
/// What a cart remembers. Golem keeps it through crashes and restarts, and
/// `std.Json` lets the SDK save it in snapshots.
@derive(std.Json)
pub struct CartState {
    pub owner: str,
    pub lines: Vec<Line>,
    pub paid: bool,
    /// Added in a later revision. A snapshot from before has no coupon, and
    /// gets the default.
    pub coupon: Option<str> = .None,
    /// The number of the last `hold`. An older expiry finds another number.
    pub holds: u32 = 0,
}

/// One product in the cart. It is part of the state and a result, so it
/// derives both `std.Json` and `golem.Schema`.
@derive(std.Json, golem.Schema, Eq, Show)
pub struct Line {
    pub sku: str,
    pub quantity: u32,
    /// The price of one piece, in cents.
    pub cents: u64,
}
```

<!-- snippet: docs/snippets/actors/src/cart.blood#failures -->
```blood
/// The cart has nothing to pay for.
@derive(golem.Schema, Eq, Show)
pub struct Empty {}

/// Why the cart does not take a change.
@derive(golem.Schema, Eq, Show)
pub enum Refused {
    AlreadyPaid,
    TooMany { most: u32 },
}
```

<!-- snippet: docs/snippets/actors/src/cart.blood#service -->
```blood
/// A customer's cart. Each owner has one: `Cart("ana")`.
@derive(golem.Actor)
@golem.Actor(snapshot: "every 5", mount: "/carts/{owner}")
pub service Cart {
    /// Starts an empty cart.
    fn new(owner: str) -> CartState

    /// Puts a product into the cart, and returns the number of lines.
    @golem.prompt(text: "Put a product into the customer's cart")
    fn add(mut state: CartState, sku: str, quantity: u32, cents: u64) -> u32 fails { Refused }

    /// What is in the cart.
    @golem.read_only
    fn lines(state: CartState) -> Vec<Line>

    /// The sum of all lines, in cents.
    @golem.read_only
    @golem.get(path: "/total")
    fn total(state: CartState) -> u64

    /// Pays, and returns the sum.
    fn pay(mut state: CartState) -> u64 fails { Empty, Refused }

    /// Keeps the cart for this many seconds. Then `expire` empties it, unless it
    /// was paid. A later `hold` replaces this one.
    fn hold(mut state: CartState, seconds: u32) fails { golem.RemoteError }

    /// Empties the cart, unless it was paid or held again since `hold` number `of`.
    /// Golem calls it at the time that `hold` chose.
    fn expire(mut state: CartState, of: u32) -> bool
}
```

`new` returns the state; its parameters are the actor's identity, so `Cart("ana")` is always the same actor. Doc comments become descriptions in Golem. `std.Json` on the state is needed only with `snapshot:` (see `golem-custom-snapshot-blood`). Parameter and result types: see `golem-describe-values-blood`.

## The layer

<!-- snippet: docs/snippets/actors/src/cart_live.blood#layer -->
```blood
/// The most pieces of one product in a cart.
const MOST_PIECES: u32 = 20

pub layer Cart.Live: Cart needs { golem.Api } {
    fn new(owner: str) -> CartState {
        CartState { owner: owner.clone(), lines: [], paid: false }
    }

    // `mut state` runs from start to end without a pause, so it changes the
    // state directly. It checks first: a change before `fail` would stay.
    fn add(mut state: CartState, sku: str, quantity: u32, cents: u64) -> u32 fails { Refused } {
        if state.paid { fail Refused.AlreadyPaid }
        if quantity > MOST_PIECES { fail Refused.TooMany { most: MOST_PIECES } }

        state.lines.push(Line { sku: sku.clone(), quantity, cents })
        state.lines.len().to_u32()
    }

    fn lines(state: CartState) -> Vec<Line> { state.lines.clone() }

    fn total(state: CartState) -> u64 { sum_of(state.lines) }

    fn pay(mut state: CartState) -> u64 fails { Empty, Refused } {
        if state.paid { fail Refused.AlreadyPaid }
        if state.lines.is_empty() { fail Empty {} }

        state.paid = true
        sum_of(state.lines)
    }

    // The cart does not sleep: it asks Golem to call `expire` later, and takes
    // other calls in the meantime.
    fn hold(mut state: CartState, seconds: u32) fails { golem.RemoteError } {
        let me = Cart.Client.new(state.owner)?
        defer Cart.Client.close(move me)

        let next = state.holds + 1
        let when = std.time.Timestamp { ns: golem.now().ns + seconds.to_i64() * 1000000000 }
        golem.Scheduled.close(me.expire_call(next).at(when)?)
        state.holds = next
    }

    fn expire(mut state: CartState, of: u32) -> bool {
        if state.paid || of != state.holds { return false }
        state.lines.clear()
        true
    }
}

/// The price of all lines, in cents.
fn sum_of(lines: [Line]) -> u64 {
    let sum = 0u64
    for l in lines { sum = sum + l.quantity.to_u64() * l.cents }
    sum
}
```

`hold` does not sleep: it plans a call of `expire` and returns, so the cart takes other calls in between (`golem-schedule-future-call-blood`). A method that waits for something, here another actor, takes `mut cx: golem.Cx<S>`, lists `golem.Cancelled`, and reaches the state through `cx.with_state`:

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

## Serving it

`src/main.blood` of a new application serves one actor, `Shelf` in the one below. Each new actor goes into three places: `needs` and `serve` of `App`, and its layer into the last `provide`. For the cart: `docs_actors.Cart` in `needs`, `docs_actors.Cart.serve(mut call)?` in `serve`, `docs_actors.Cart.Live` in `provide`. A missing `serve` line compiles and passes the tests; only `golem deploy` then fails with `Manifest declares an agent that is not exported by any component`.

<!-- snippet: docs/snippets/cli/src/main.blood#main -->
```blood
/// The entry point of the component. For another actor, add it to `needs` and `serve` of
/// `App`, and its layer to the last `provide`.
namespace docs_cli.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_cli.Shelf } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_cli.Shelf.serve(mut call)?
    }
}

/// Golem enters the component here.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_cli.Shelf.Live, App } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

Then list the type in `golem.yaml`, by its name in Golem (`@golem.Actor(name: ..)` or the service's name):

```yaml
agents:
  Cart: {}
```

## Tests and checks

`blood test` runs without Golem. `golem.problems()` finds what Golem would refuse at deployment:

<!-- snippet: docs/snippets/cli/src/main_tests.blood#problems -->
```blood
namespace docs_cli.main;

test "Golem takes this component" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_cli.Shelf.Live, App } {
            let problems = golem.problems()
            // `blood test` shows these lines when the test fails.
            for p in problems { dbg(p.clone()) }
            assert problems == []
        }
    }
}
```

<!-- snippet: docs/snippets/actors/src/cart_tests.blood#test -->
```blood
// `golem.Rt` and `golem.raw.Raw` stand for the host. Code that needs
// `golem.Api` compiles, but a call that would reach Golem stops the test.
test "a cart adds lines and refuses too many pieces" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { Cart.Live } {
            let cart = Cart.new("ana")
            assert Cart.add(mut cart, "tea", 2, 450)? == 1
            assert Cart.total(cart) == 900

            let refused = try Cart.add(mut cart, "cups", 21, 300)
            assert refused == .Err(Refused.TooMany { most: 20 })

            assert Cart.pay(mut cart)? == 900
            // `pay` names two failures, so `try` gives an `Option`.
            let again: Option<u64> = try Cart.pay(mut cart)
            assert again == .None
        }
    }
}
```

Then `golem build`, `golem deploy --yes`, and try it: `golem actor invoke 'Cart("ana")' add '"tea"' 2 450` prints `{ ok: 1 }`; a failure prints `{ error: { tag: "TooMany", value: { most: 20 } } }`.

## After the next deploy

A deploy makes a new revision of the component, but actors that exist keep running the revision they started with (`Component revision` in `golem actor get '<id>'`). Only new actors get the new code. Move existing ones explicitly:

- One actor: `golem actor update '<id>' --await`. It replays the actor's log with the new code; `golem actor update '<id>' manual --await` hands over a snapshot instead, which works only if the revision the actor runs already took snapshots (`golem-custom-snapshot-blood`).
- All actors of the deployed components: `golem deploy --yes --update-actors automatic` (or `manual`).
- State you can throw away: `golem deploy --yes --reset` deploys and then deletes the existing actors.

See `golem-update-running-agents` for when an update fails.

Related: `golem-call-another-agent-blood`, `golem-add-config-blood`, `golem-stateless-agent-blood`.

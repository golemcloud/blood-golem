---
name: golem-add-agent-blood
description: Adds a new agent type to a Golem application written in Blood, with the Blood SDK `golem`. Use when the user asks to create, add or define an agent, a durable service, agent methods or agent state in a Blood Golem project, or when Blood code with `@derive(golem.Agent)` does not compile. Read it before writing any agent code, because Blood looks like Rust but is not.
---

# Adding an agent in Blood

An agent type is a Blood `service` with `@derive(golem.Agent)`. Its implementation is a `layer`, the component's `App` layer serves it, and `golem.yaml` lists it. Run `blood guide` once before you write Blood; do not guess its syntax.

## Mistakes that come from writing Rust

- There is no `impl Trait for Struct` and no `self`. The state is a plain value that each method takes as its first parameter: `state: S` reads it, `mut state: S` changes it, `mut cx: golem.Cx<S>` can wait.
- Failures are not `Result` returns. Write `-> T fails { E1, E2 }` and `fail E1 { .. }`; `?` passes a failure on. Each failure type derives `golem.Schema`; at most 5 kinds per method.
- There is no `async`/`.await`. A method that waits takes `mut cx: golem.Cx<S>`, passes `mut cx.io` to whatever waits, and must list `golem.Cancelled` after `fails`. Otherwise the deriver says: `a method that can wait can be cancelled: add fails { golem.Cancelled }`.
- `std.time.sleep` blocks the whole agent. Use `golem.sleep(mut cx.io, d)?`.
- Paths use dots (`golem.Cx`, `.Some(x)`), `let` is mutable (`let mut` is an error), text is `str` with `"${x}"`, attributes are `@derive(..)`, and the last expression is the result.
- Clients, pending calls and promises are linear handles. Close each one: `defer Stock.Client.close(move s)`.
- A declared failure is an ordinary answer: changes to `mut state` made before `fail` stay. Check first, change afterwards.
- `assert` or a trap fails the invocation, and Golem then refuses every further call to that agent until somebody runs `golem agent revert`. Refuse bad input with `fail`.
- `try f()` gives a `Result` only for one kind of failure; with two or more write `let x: Option<T> = try f()`.
- Blood 0.0.19 refuses `cx.with_state { .. }` directly in a layer method whose result is exactly `str`, with `unsupported closure: a closure is second-class`. Move the body into a function with `needs { golem.Api }`, or return a struct.
- Methods may not be called `close`, `bind` or `copy`: the client uses those names.

## Golem 1.6 runs one call of an agent at a time

While a method waits (sleep, remote call, promise), every other call to the same agent stays queued until it ends. Only a cached answer of a `@golem.read_only` method comes back at once. So a method must never wait for something that another method of the same agent provides: that is a deadlock. What ends a wait comes from outside: a timer, another agent, a promise completed through Golem's API, a webhook. Inside one call, several waits can run at once (started calls, `cx.io.any`). `cx.with_state` exists because Golem 2.0 will overlap calls; code that uses it stays right then.

## The interface

<!-- snippet: docs/snippets/agents/src/cart.blood#state -->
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

<!-- snippet: docs/snippets/agents/src/cart.blood#failures -->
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

<!-- snippet: docs/snippets/agents/src/cart.blood#service -->
```blood
/// A customer's cart. Each owner has one: `Cart("ana")`.
@derive(golem.Agent)
@golem.Agent(snapshot: "every 5", mount: "/carts/{owner}")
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

    /// Empties the cart after this many seconds, unless it was paid by then.
    fn expire(mut cx: golem.Cx<CartState>, seconds: u32) -> bool fails { golem.Cancelled }
}
```

`new` returns the state; its parameters are the agent's identity, so `Cart("ana")` is always the same agent. Doc comments become descriptions in Golem. `std.Json` on the state is needed only with `snapshot:` (see `golem-custom-snapshot-blood`). Parameter and result types: see `golem-describe-values-blood`.

## The layer

<!-- snippet: docs/snippets/agents/src/cart_live.blood#layer -->
```blood
pub layer Cart.Live: Cart needs { golem.Api } {
    fn new(owner: str) -> CartState {
        CartState { owner: owner.clone(), lines: [], paid: false }
    }

    // `mut state` runs from start to end without a pause, so it changes the
    // state directly.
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

    // A method that waits takes `golem.Cx` instead of the state, and reaches the
    // state only inside `with_state`. Golem 1.6 holds the other calls to this
    // cart back until the method ends; Golem 2.0 will let them run during the
    // wait, and then this code stays right.
    fn expire(mut cx: golem.Cx<CartState>, seconds: u32) -> bool fails { golem.Cancelled } {
        golem.sleep(mut cx.io, std.time.seconds(seconds.to_i64()))?

        cx.with_state { mut s =>
            if s.paid {
                false
            } else {
                s.lines.clear()
                true
            }
        }
    }
}
```

## Serving it

Each new agent goes into three places: `needs` and `serve` of `App`, and its layer into the last `provide` (here the bundle `Agents`). A missing `serve` line compiles and passes the tests; only `golem deploy` then fails with `Manifest declares an agent that is not exported by any component`.

<!-- snippet: docs/snippets/agents/src/main.blood#app -->
```blood
/// Everything this component offers. Each agent takes the calls that are
/// meant for it and leaves the others alone.
layer App: golem.Component needs {
    golem.Api,
    docs_agents.Cart,
    docs_agents.Stock,
    docs_agents.Checkout,
    docs_agents.Mailer,
    docs_agents.Prices,
    docs_agents.Draft,
    docs_agents.Desk,
    docs_agents.Restocker,
    docs_agents.Batch,
    docs_agents.Ledger,
    docs_agents.Inspector,
    docs_agents.Shelf,
    docs_agents.Shipping,
} {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_agents.Cart.serve(mut call)?
        docs_agents.Stock.serve(mut call)?
        docs_agents.Checkout.serve(mut call)?
        docs_agents.Mailer.serve(mut call)?
        docs_agents.Prices.serve(mut call)?
        docs_agents.Draft.serve(mut call)?
        docs_agents.Desk.serve(mut call)?
        docs_agents.Restocker.serve(mut call)?
        docs_agents.Batch.serve(mut call)?
        docs_agents.Ledger.serve(mut call)?
        docs_agents.Inspector.serve(mut call)?
        docs_agents.Shelf.serve(mut call)?
        docs_agents.Shipping.serve(mut call)?
    }
}
```

<!-- snippet: docs/snippets/agents/src/main.blood#dispatch -->
```blood
/// Golem enters the component here. Each `provide` may only use what the ones
/// around it provide, so the SDK's runtime comes first and the agents last.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, Agents, App } {
            golem.entry.dispatch(export, state, args)
        }
    }
}

/// The layers of all agents.
bundle Agents = {
    docs_agents.Cart.Live,
    docs_agents.Stock.Live,
    docs_agents.Checkout.Live,
    docs_agents.Mailer.Live,
    docs_agents.Prices.Live,
    docs_agents.Draft.Live,
    docs_agents.Desk.Live,
    docs_agents.Restocker.Live,
    docs_agents.Batch.Live,
    docs_agents.Ledger.Live,
    docs_agents.Inspector.Live,
    docs_agents.Shelf.Live,
    docs_agents.Shipping.Live,
}
```

Then list the type in `golem.yaml`, by its name in Golem (`@golem.Agent(name: ..)` or the service's name):

```yaml
agents:
  Cart: {}
```

## Tests and checks

`blood test` runs without Golem. `golem.problems()` finds what Golem would refuse at deployment:

<!-- snippet: docs/snippets/agents/src/main_tests.blood#problems -->
```blood
test "Golem takes this component" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, Agents, App } { assert golem.problems() == [] }
    }
}
```

<!-- snippet: docs/snippets/agents/src/cart_tests.blood#test -->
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

Then `golem build`, `golem deploy --yes`, and try it: `golem agent invoke 'Cart("ana")' add '"tea"' 2 450` prints `{ ok: 1 }`; a failure prints `{ error: { tag: "TooMany", value: { most: 20 } } }`.

Related: `golem-call-another-agent-blood`, `golem-add-config-blood`, `golem-stateless-agent-blood`.

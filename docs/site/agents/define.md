# Defining an agent

An agent is a durable piece of state with methods that Golem keeps alive through crashes, restarts and updates. In Blood you describe it as a `service`, write its behaviour in a `layer`, and let `@derive(golem.Agent)` produce everything Golem needs.

## The smallest agent

A cart has a state, a few failures, and a service that lists its methods:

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

The layer says how each method works:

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

The component serves every agent through one `golem.Component` layer, and the entry point provides the layers:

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

Finally `golem.yaml` lists the agent type under `agents:`:

```yaml
agents:
  Cart: {}
```

Build and deploy it, and call it:

```shell
golem build
golem deploy --yes
golem agent invoke 'Cart("ana")' add '"tea"' 2 450
```

The call prints `{ ok: 1 }`. Try `add '"cups"' 21 300` and it prints `{ error: { tag: "TooMany", value: { most: 20 } } }`.

## The parameters of `new` are the agent's identity

`new` returns the first state. Its parameters name the agent: every call to `Cart("ana")` reaches the same cart, and `Cart("bo")` is another one. Golem creates an agent on its first call, so there is no separate step to create one; see [Instances](./instances.md) for creating one with settings of its own.

The service's name is the agent type's name in Golem. `@golem.Agent(name: "ShoppingCart")` chooses another one.

## The first parameter says how a method uses the state

There is no `self`. Each method takes the state as its first parameter, in one of three ways:

- `state: S` only reads it.
- `mut state: S` changes it. The method runs from start to end without a pause.
- `mut cx: golem.Cx<S>` can wait: for a timer, another agent, a promise. It reaches the state only inside `cx.with_state { mut s => .. }`, and passes `mut cx.io` to whatever waits.

A method that can wait can also be cancelled, so it must list `golem.Cancelled` among its failures. Without it, the compiler says `expire: a method that can wait can be cancelled: add fails { golem.Cancelled }`.

::: warning Golem 1.6 runs one call of an agent at a time
While a method waits, every other call to the same agent stays in the queue until it has ended, reading calls too. Only a cached answer of a [read-only method](./state-and-updates.md#read-only-methods-answer-from-a-cache) comes back at once. So a method must never wait for something that another method of the same agent provides; that is a deadlock. What ends a wait has to come from outside: a timer, another agent, a promise completed through Golem's API, a webhook. Inside one call, several waits can still run together, see [Calling](./calling.md).
:::

## Failures are declared, not returned

A method lists what can go wrong after `fails`, and `fail` ends it with one of those values. `?` passes a failure on. The caller receives each kind with its own type, so `Cart.pay` above can end with `Empty` or with `Refused`.

- Each failure type derives `golem.Schema`, like any value that crosses the boundary. See [Values](./values.md).
- A method has at most five kinds of failure, with different names. Combine more of them in an enum.
- `golem.Cancelled` is not sent to the caller; it only says that the method may wait.

Do not stop a method with `assert` or anything that traps. Golem then counts the call as failed, and refuses every later call to that agent until somebody takes the failed one back with `golem agent revert '<id>' --number-of-invocations 1`.

## Doc comments are descriptions

The doc comments of the service, its methods and their types reach Golem as descriptions. `@golem.prompt(text: "..")` adds a hint for language models that pick methods. `golem agent-type get Cart` prints the agent's description.

## Tests run without Golem

`blood test` runs ordinary Blood tests. Inside `provide { golem.Rt, golem.raw.Raw }`, code that needs Golem compiles, but a call that would reach the host stops the test. So test the logic of the layer directly:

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

`golem.problems()` finds what Golem would refuse at deployment, such as two agents with the same name:

<!-- snippet: docs/snippets/agents/src/main_tests.blood#problems -->
```blood
test "Golem takes this component" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, Agents, App } { assert golem.problems() == [] }
    }
}
```

One mistake neither finds: an agent that is in `needs` but not in `serve` of `App` compiles and passes the tests, and `golem deploy` then fails with `Manifest declares an agent that is not exported by any component`.

## Blood is not Rust

Code for agents in Rust looks similar, and a few habits from it do not compile:

- `let` is mutable; `let mut` is an error. Paths use dots: `golem.Cx`, `.Some(x)`.
- Texts are `str`, written with `"${x}"`. Attributes are `@derive(..)`.
- Handles such as clients, pending calls and promises are linear: close each with `defer X.close(move x)`.
- `try f()` turns one kind of failure into a `Result`. For two or more, write `let x: Option<T> = try f()`.
- `std.time.sleep` blocks the agent; `golem.sleep(mut cx.io, d)?` waits as Golem expects.

`blood guide` prints the language guide.

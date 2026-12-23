# Defining an actor

An actor is a durable piece of state with methods that Golem keeps alive through crashes, restarts and updates. In Blood you describe it as a `service`, write its behaviour in a `layer`, and let `@derive(golem.Actor)` produce everything Golem needs.

The other building block of Golem is the [function](../functions/define.md): stateless, with a fresh sandbox for each call. Older texts about Golem say agent for actor and tool for function, and `golem.yaml` still has the keys `agents` and `tools`.

## The smallest actor

A cart has a state, a few failures, and a service that lists its methods:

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

The layer says how each method works:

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

The component serves every actor through one `golem.Component` layer, `App`, and the entry point provides the layers. `src/main.blood` of a new application serves one actor, `Shelf` in the one below. Each new actor goes into three places: `needs` and `serve` of `App`, and its layer into the last `provide`. For the cart: `docs_actors.Cart` in `needs`, `docs_actors.Cart.serve(mut call)?` in `serve`, and `docs_actors.Cart.Live` in `provide`.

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

Finally `golem.yaml` lists the actor type under `agents:`:

```yaml
agents:
  Cart: {}
```

Build and deploy it, and call it:

```shell
golem build
golem deploy --yes
golem actor invoke 'Cart("ana")' add '"tea"' 2 450
```

The call prints `{ ok: 1 }`. Try `add '"cups"' 21 300` and it prints `{ error: { tag: "TooMany", value: { most: 20 } } }`.

## The parameters of `new` are the actor's identity

`new` returns the first state. Its parameters name the actor: every call to `Cart("ana")` reaches the same cart, and `Cart("bo")` is another one. Golem creates an actor on its first call, so there is no separate step to create one; see [Instances](./instances.md) for creating one with settings of its own.

The service's name is the actor type's name in Golem. `@golem.Actor(name: "ShoppingCart")` chooses another one.

## The first parameter says how a method uses the state

There is no `self`. Each method takes the state as its first parameter, in one of three ways:

- `state: S` only reads it.
- `mut state: S` changes it. The method runs from start to end without a pause.
- `mut cx: golem.Cx<S>` can wait: for a timer, another actor, a promise. It reaches the state only inside `cx.with_state { mut s => .. }`, and passes `mut cx.io` to whatever waits.

A method that can wait can also be cancelled, so it must list `golem.Cancelled` among its failures. Without it, the compiler names the method: `<method>: a method that can wait can be cancelled: add fails { golem.Cancelled }`.

::: warning Golem 1.6 runs one call of an actor at a time
While a method waits, every other call to the same actor stays in the queue until it has ended, reading calls too. Only a cached answer of a [read-only method](./state-and-updates.md#read-only-methods-answer-from-a-cache) comes back at once. So a method must never wait for something that another method of the same actor provides; that is a deadlock. What ends a wait has to come from outside: a timer, another actor, a promise completed through Golem's API, a webhook. Inside one call, several waits can still run together, see [Calling](./calling.md).
:::

## Failures are declared, not returned

A method lists what can go wrong after `fails`, and `fail` ends it with one of those values. `?` passes a failure on. The caller receives each kind with its own type, so `Cart.pay` above can end with `Empty` or with `Refused`.

- Each failure type derives `golem.Schema`, like any value that crosses the boundary. See [Values](./values.md).
- A method has at most five kinds of failure, with different names. Combine more of them in an enum.
- `golem.Cancelled` is not sent to the caller; it only says that the method may wait.

Do not stop a method with `assert` or anything that traps. Golem then counts the call as failed, and refuses every later call to that actor until somebody takes the failed one back with `golem actor revert '<id>' --number-of-invocations 1`.

## Doc comments are descriptions

The doc comments of the service, its methods and their types reach Golem as descriptions. `@golem.prompt(text: "..")` adds a hint for language models that pick methods. `golem actor-type get Cart` prints the actor's description.

## Tests run without Golem

`blood test` runs ordinary Blood tests. Inside `provide { golem.Rt, golem.raw.Raw }`, code that needs Golem compiles, but a call that would reach the host stops the test. So test the logic of the layer directly:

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

`golem.problems()` finds what Golem would refuse at deployment, such as two actors with the same name:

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

One mistake neither finds: an actor that is in `needs` but not in `serve` of `App` compiles and passes the tests, and `golem deploy` then fails with `Manifest declares an agent that is not exported by any component`.

## Blood is not Rust

Code for actors in Rust looks similar, and a few habits from it do not compile:

- `let` is mutable; `let mut` is an error. Paths use dots: `golem.Cx`, `.Some(x)`.
- Texts are `str`, written with `"${x}"`. Attributes are `@derive(..)`.
- Handles such as clients, pending calls and promises are linear: close each with `defer X.close(move x)`.
- `try f()` turns one kind of failure into a `Result`. For two or more, write `let x: Option<T> = try f()`.
- `std.time.sleep` blocks the actor; `golem.sleep(mut cx.io, d)?` waits as Golem expects.

`blood guide` prints the language guide.

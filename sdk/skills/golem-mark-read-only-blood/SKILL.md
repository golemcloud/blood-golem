---
name: golem-mark-read-only-blood
description: Marks methods of a Blood Golem actor (agent) as read-only with `@golem.read_only`, so that Golem caches their results and answers them while the actor is busy, and HTTP GET endpoints send cache headers. Use when the user wants a query or getter method, result caching, a method that must not change anything, or fast reads of an actor in a Blood project.
---

# Read-only methods in Blood

`@golem.read_only` promises that a method only reads the state. Golem then keeps its result for each input until the next call that may change the actor, and gives it out without running the method again. Such a cached answer comes back at once even while another call of the actor runs or waits in the queue; every other call waits for its turn, since Golem 1.6 runs one call of an actor at a time. So a cached answer can be old: it shows the state before the change that runs. Measured: `total` answered 450 while a call that emptied the cart was running.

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

## Rules

- The method takes `state: S`. With `mut state: S` the deriver says `a read-only method takes state: S, not mut state: S`.
- Ephemeral actors have none: `an ephemeral actor has no read-only methods`.
- Keep the result a function of the state and the parameters. Reading the clock, random numbers, settings or the environment makes a cached answer wrong, and Golem does not notice it.
- A read-only method that calls another actor, even with `trigger`, fails with `Read-only agent method attempted a side effect`, and the actor then refuses every further call until `golem actor revert '<id>' --number-of-invocations 1` takes the failed call back.
- A method that takes `caller: golem.agent.common.Principal` has its own cached result for each caller, and its HTTP answers are `private`. Without such a parameter one cached result serves every caller.

## Cache options

- `@golem.read_only`: until the next call that is not read-only.
- `@golem.read_only(ttl: "30s")`: also at most this long (`ms`, `s`, `m`, `h`).
- `@golem.read_only(cache: false)`: never reused, but still read-only.

## Over HTTP

On a `GET` endpoint the answer carries cache headers. The cart above, mounted at `/carts/{owner}`, answers `GET /carts/ana/total` with `cache-control: public, no-cache` and an `etag`. The body is `"900"`: Golem writes 64-bit numbers as JSON strings.

Golem marks the answer `public` whenever the method takes no `Principal`, also on an endpoint with `auth: true`. A shared cache, such as a CDN, may then give one signed-in caller the answer that another one got. For an answer that depends on who asks, take `caller: golem.agent.common.Principal`, which makes it `private`. Endpoints, mounts and `auth` are in `golem-add-http-endpoint-blood` and `golem-add-http-auth-blood`.

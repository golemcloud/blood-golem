---
name: golem-mark-read-only-blood
description: Marks methods of a Blood Golem agent as read-only with `@golem.read_only`, so that Golem caches their results and answers them while the agent is busy, and HTTP GET endpoints send cache headers. Use when the user wants a query or getter method, result caching, a method that must not change anything, or fast reads of an agent in a Blood project.
---

# Read-only methods in Blood

`@golem.read_only` promises that a method only reads the state. Golem then keeps its result for each input until the next call that may change the agent, and gives it out without running the method again. Such a cached answer comes back at once even while another call of the agent waits; every other call waits for its turn, since Golem 1.6 runs one call of an agent at a time.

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

## Rules

- The method takes `state: S`. With `mut state: S` the deriver says `a read-only method takes state: S, not mut state: S`.
- Ephemeral agents have none: `an ephemeral agent has no read-only methods`.
- Keep the result a function of the state and the parameters. Reading the clock, random numbers, settings or the environment makes a cached answer wrong, and Golem does not notice it.
- A read-only method that calls another agent, even with `trigger`, fails with `Read-only agent method attempted a side effect`, and the agent then refuses every further call until `golem agent revert` takes the failed call back.
- A method that takes `caller: golem.agent.common.Principal` has its own cached result for each caller.

## Cache options

- `@golem.read_only`: until the next call that is not read-only.
- `@golem.read_only(ttl: "30s")`: also at most this long (`ms`, `s`, `m`, `h`).
- `@golem.read_only(cache: false)`: never reused, but still read-only.

## Over HTTP

On a `GET` endpoint the answer carries cache headers. The cart above, mounted at `/carts/{owner}`, answers `GET /carts/ana/total` with `cache-control: public, no-cache` and an `etag`. The body is `"900"`: Golem writes 64-bit numbers as JSON strings.

Endpoints and mounts belong to the HTTP topic; this skill only adds the mark.

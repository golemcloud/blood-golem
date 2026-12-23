---
name: golem-stateless-agent-blood
description: Makes an ephemeral (stateless) actor (agent) in a Blood Golem application with `@golem.Actor(ephemeral: true)`, which gets a fresh state for every call. Use when the user wants a stateless actor, a request handler, a pure function or converter as an actor, or no state kept between calls.
---

# Ephemeral actors in Blood

`@golem.Actor(ephemeral: true)` makes every call start with a fresh actor: Golem runs `new`, then the method, and forgets the state. Each call is a phantom of its own (see `golem-multi-instance-agent-blood`), so it can never be reached again.

<!-- snippet: docs/snippets/actors/src/prices.blood#ephemeral -->
```blood
/// Writes prices for people: `Prices("EUR")`. It keeps nothing between calls.
@derive(golem.Actor)
@golem.Actor(ephemeral: true)
pub service Prices {
    fn new(currency: str) -> PriceTag

    /// A price in cents as text, such as `4.50 EUR`.
    fn show(state: PriceTag, cents: u64) -> str

    /// Counts its calls. It always answers 1, because each call starts anew.
    fn calls(mut state: PriceTag) -> u32
}

/// What an ephemeral actor has during one call.
pub struct PriceTag { pub currency: str, pub calls: u32 }

pub layer Prices.Live: Prices {
    fn new(currency: str) -> PriceTag { PriceTag { currency: currency.clone(), calls: 0 } }

    fn show(state: PriceTag, cents: u64) -> str {
        let rest = cents % 100
        "${cents / 100}.${if rest < 10 { "0" } else { "" }}${rest} ${state.currency}"
    }

    fn calls(mut state: PriceTag) -> u32 {
        state.calls = state.calls + 1
        state.calls
    }
}
```

- The service still needs `new` and a state, even when the state is `()` or a small struct. Methods still take the state first. `mut state` may change it, but the change is gone after the call: `Prices("EUR").calls` answers `1` every time.
- A layer without `needs { golem.Api }` is fine when the methods use nothing of Golem.
- Parameters of `new` still matter: `Prices("EUR")` and `Prices("USD")` start with different states.
- An ephemeral actor may not have read-only methods: the deriver says `an ephemeral actor has no read-only methods`. It takes no snapshots either: `snapshot:` gives `an ephemeral actor has no snapshots`.
- It can call other actors and wait, with `mut cx: golem.Cx<S>` as usual (see `golem-call-another-agent-blood`).
- Golem caps each wait of an ephemeral actor at one minute (`ephemeral_max_sleep` of the server). A longer `golem.sleep` fails with `Ephemeral sleep too long`. Long waits belong in a durable actor.

Register and serve it like any other actor (`golem-add-agent-blood`). Try it:

```shell
golem actor invoke 'Prices("EUR")' show 450
golem actor invoke 'Prices("EUR")' calls
```

The first prints `"4.50 EUR"`, the second `1`, however often it runs.

## When not to use it

Use a durable actor (the default) when one call depends on an earlier one, for counters, carts, workflows and sagas, and when Golem has to recover a call after a crash that already had effects outside. Ephemeral actors suit converters, validators and request handlers that keep nothing.

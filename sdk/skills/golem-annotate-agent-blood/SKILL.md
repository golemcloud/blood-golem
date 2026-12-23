---
name: golem-annotate-agent-blood
description: Adds descriptions and prompt hints to the actors (agents) and methods of a Blood Golem application, so that people, other programs and language models know what each one does. Use when the user asks for descriptions, documentation, prompts or hints on actor methods or parameters, or wants an actor to be usable as a tool by an LLM.
---

# Describing actors and methods in Blood

Blood has no `#[description]` attribute. The description of an actor, a method, a type, a field or a case is its doc comment (`///`). The deriver sends it to Golem, and `golem actor-type get` shows it.

A prompt hint, a short sentence that tells a model when to call a method, is `@golem.prompt(text: "..")`:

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

- `@golem.prompt` goes on a method of the service, never on the layer. The layer's doc comments are not sent.
- A hint for the actor type as a whole is the setting `prompt` of `@golem.Actor(prompt: "..")`.
- Write the doc comment for a person: what the method does, its parameters, and when it fails. Write the prompt as a request a user would make: `"Put a product into the customer's cart"`.
- Both change nothing at run time.
- Parameters have no doc comments of their own. Say what they mean in the method's comment, or give them a type whose fields have comments. `@golem.param.examples(name: "..")`, `@golem.param.aliases(..)` and `@golem.param.deprecated(..)` add more for the programs and models that read the schema: see `golem-describe-values-blood`.

Check the result after `golem deploy --yes`:

```shell
golem actor-type get Cart
```

It prints the constructor and the actor's description, such as `Description: A customer's cart. Each owner has one: Cart("ana").`, but not the methods. Code reads those through reflection (`golem-agent-reflection-blood`): `golem.actor_type("Cart")` gives `golem.MethodType` values with `doc` and `prompt`, so the method above reads back as `add: Puts a product into the cart, and returns the number of lines. (Put a product into the customer's cart)`.

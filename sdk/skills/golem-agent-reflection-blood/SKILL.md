---
name: golem-agent-reflection-blood
description: Calls Golem actors (agents) whose types the Blood code does not know when it is compiled, by discovering actor types and methods at run time (`golem.actor_types`, `golem.actor_type`), describing their inputs as JSON Schema, and calling them with JSON; or calls an actor of another component or language through a typed client of its own. Use when the user asks about reflection, discovery, dynamic or JSON calls, actors as tools for an LLM, or calling an actor by its id string in a Blood project.
---

# Reflection in Blood

Pick the narrowest way:

1. The actor is in the same application: use its generated client (`golem-call-another-agent-blood`).
2. The methods are known, but the actor lives in another component, project or language: declare the part you need as a service, and use only its client.
3. The type or the method is chosen at run time, such as tools for a language model: discover it, and call with JSON.

## A typed client for a foreign actor

Write a service with the methods you call, with the same parameter and result types, and give it the actor's name in Golem. Do not add it to `App` and give it no layer: only `StockView.Client` is used. The first parameter only tells the deriver how the method uses the state; the remote actor decides.

<!-- snippet: docs/snippets/actors/src/inspector.blood#foreign -->
```blood
/// The part of `Stock` that this code needs, for an actor that is written in
/// another project or language. Only its client is used: it is not served.
@derive(golem.Actor)
@golem.Actor(name: "Stock")
pub service StockView {
    fn new(sku: str) -> u32
    fn refill(state: u32, pieces: u32) -> u32
}
```

<!-- snippet: docs/snippets/actors/src/inspector.blood#shelf -->
```blood
/// Uses the typed view of `Stock`.
@derive(golem.Actor)
pub service Shelf {
    fn new(name: str) -> u32

    /// Refills a stock through the view, and returns the pieces.
    fn fill(mut cx: golem.Cx<u32>, sku: str, pieces: u32) -> u32 fails { golem.Cancelled, golem.RemoteError }
}

pub layer Shelf.Live: Shelf needs { golem.Api } {
    fn new(name: str) -> u32 { 0 }

    fn fill(mut cx: golem.Cx<u32>, sku: str, pieces: u32) -> u32 fails { golem.Cancelled, golem.RemoteError } {
        let stock = StockView.Client.new(sku)?
        defer StockView.Client.close(move stock)
        stock.refill(mut cx.io, pieces)?
    }
}
```

`StockView.Client.bind(id)` takes an id string instead, such as one from invocation metadata.

## Discovery and JSON calls

- `golem.actor_types()` lists the actor types of the environment; `golem.actor_type(name)` and `golem.actor_type_of("Stock(\"tea\")")` find one, or `.None`.
- A `golem.ActorType` has `name()`, `doc()`, `is_ephemeral()`, `methods()`, `method(name)`, `new_params()`, and `open(params, options)`, which opens an actor with a JSON object of the parameters of `new`.
- A `golem.MethodType` has `name`, `doc`, `prompt`, `params` and `result` (schema graphs), and `read_only`. `golem.json_schema_of(m.params)` describes the input for a model.
- `m.fetch(remote, mut io, params)` calls with a JSON object and returns `std.json.Value`. A method that can fail answers `{"ok": ..}` or `{"err": ..}`; one that returns nothing gives `null`. `m.call(..)` prepares the call for `start` and `MethodType.wait`, as with typed clients.
- `golem.Remote.bind("", id)` opens any actor by its id; `golem.parse_actor_id(id)` takes an id apart, and `kind.actor_id(params, phantom)` builds one.
- `kind.set(options, "path", json)` replaces a setting of a new actor with a JSON value.
- `golem.Remote.bind_with(type, id, options)` is `bind` with `golem.NewOptions` settings, for an actor that may not exist yet.
- Values with streams or other handles: `golem.Remote.open_tree(type, args, options)`, `golem.Invocation.of_tree(remote, method, args)` and `pending.wait_tree(mut io)` take and give `golem.core.types.SchemaValueTree` instead of JSON.
- For Golem functions, `command.with_defaults(params)` of a `golem.CommandType` adds the defaults of the arguments that a JSON object leaves out.

## Finding actors

- `golem.self_id()` and `golem.self_metadata()`: the running actor's id and metadata (status, revision, settings, environment). `golem.metadata_of(id)` gives another actor's, or `.None`.
- `golem.component_id("app:component")` finds a component. `golem.actor_id(component, "Cart(\"ana\")")` builds an id whether or not the actor exists; `golem.existing_actor_id` gives `.None` for a missing one.
- `golem.find_actors(component, queries, precise)` lists actors. Each `golem.ActorQuery` is conditions that all hold (`name`, `status`, `revision`, `created`, `env`, `config`); any query may match, and none matches all. `precise: true` reads the current status, slower.

<!-- snippet: docs/snippets/actors/src/inspector.blood#find -->
```blood
fn find(state: u32, prefix: str) -> (str, u64, bool) fails { Unknown } {
    let me = golem.self_id() catch { _ => fail unknown("Golem does not say who this is") }
    let .Some(component) = golem.component_id("docs:actors") else { fail unknown("no component docs:actors") }

    // Each query is a list of conditions that all hold; any query may match.
    let query = golem.ActorQuery.new().name(.StartsWith, prefix)
    let found = golem.find_actors(component, [query], false) catch { _ => fail unknown("cannot list actors") }

    // `actor_id` would give the id whether or not the actor exists.
    let ana = golem.existing_actor_id("docs:actors", "Cart(\"ana\")")
    (me.agent_id.clone(), found.len(), ana.is_some())
}
```

<!-- snippet: docs/snippets/actors/src/inspector.blood#lookup -->
```blood
fn kind_of(name: str) -> golem.ActorType needs { golem.Api } fails { Unknown } {
    match golem.actor_type(name) { .Some(t) => t, .None => fail unknown("no actor type is called `${name}`") }
}

fn method_of(t: golem.ActorType, name: str) -> golem.MethodType fails { Unknown } {
    match t.method(name) { .Some(m) => m, .None => fail unknown("`${t.name()}` has no method `${name}`") }
}

fn json(text: str) -> std.json.Value fails { Unknown } {
    std.json.Value.parse(text) catch { _ => fail unknown("`${text}` is no JSON") }
}
```

<!-- snippet: docs/snippets/actors/src/inspector.blood#call-json -->
```blood
let actor = kind.open(new, golem.NewOptions.new()) catch {
    golem.BadValue { reason } => fail unknown(reason),
    e => fail unknown(std.text.show(e)),
}
defer golem.Remote.close(move actor)

// A method that can fail answers `{"ok": ..}` or `{"err": ..}`.
m.fetch(actor, mut io, params) catch {
    golem.Cancelled {} => fail golem.Cancelled {},
    golem.BadValue { reason } => fail unknown(reason),
    e => fail unknown(std.text.show(e)),
}
```

## JSON as Golem reads it

Golem checks JSON against the method's schema before the call. 64-bit numbers are strings (`"900"`), a `str` with limits is `{"text": ".."}`, a quantity is `{"mantissa": "15", "scale": 1, "unit": "kg"}`, an enum case without value is `"Forever"` and one with a value `{"Days": 3}`. See `golem-describe-values-blood`. Values with streams or other handles have no JSON form; `MethodType.fetch` refuses such methods before calling.

## Check it

```shell
golem actor invoke 'Inspector("i")' input_of '"Stock"' '"take"'
golem actor invoke 'Inspector("i")' call '"Stock"' '"{\"sku\": \"tea\"}"' '"take"' '"{\"pieces\": 1}"'
```

The first prints the JSON Schema `{"type":"object","properties":{"pieces":{"type":"integer","minimum":0,"maximum":4294967295}},..}`, the second `{"ok":7}` or `{"err":{"left":..}}`.

# Reflection

Reflection lets an actor work with actor types that its code does not know when it is compiled: list them, read their methods and schemas, and call them with JSON. It is how an actor offers other actors to a language model as tools, and how it reaches actors written in other languages.

## Three ways to call an actor

Pick the narrowest one:

1. The actor type is in the same application: use its generated client, see [Calling](./calling.md).
2. Its methods are known, but it lives in another component, project or language: describe it with a service of your own.
3. The type or the method is chosen at run time: discover it, and call with JSON.

## A service of your own describes a foreign actor

Declare the methods you need, with the same parameter and result types, and give the service the actor's name in Golem. It gets no layer and is not served; only its client is used:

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

`golem actor invoke 'Shelf("s")' fill '"tea"' 4` refilled `Stock("tea")` through the view. The first parameter of a method only tells the deriver how to read the declaration; `refill` takes `state: u32` here and `mut state: u32` in `Stock`, and the call works. `golem.problems()` does not see the view, since it is not served. `StockView.Client.bind(id)` opens an actor by an id string.

## Discovery lists the deployed actor types

<!-- snippet: docs/snippets/actors/src/inspector.blood#inspector -->
```blood
/// Looks at the actor types of the environment, and calls them with JSON.
@derive(golem.Actor)
pub service Inspector {
    fn new(name: str) -> u32

    /// The names of all actor types.
    fn kinds(state: u32) -> Vec<str>

    /// Each method with its description and prompt hint, as Golem has them.
    fn methods(state: u32, actor: str) -> Vec<str> fails { Unknown }

    /// This actor's id, how many actors of the component have ids that start
    /// with `prefix`, and whether `Cart("ana")` exists.
    fn find(state: u32, prefix: str) -> (str, u64, bool) fails { Unknown }

    /// What a method takes, as a JSON Schema.
    fn input_of(state: u32, actor: str, method: str) -> str fails { Unknown }

    /// Calls a method. `new` and `params` are JSON objects with the parameters.
    fn call(mut cx: golem.Cx<u32>, actor: str, new: str, method: str, params: str) -> str
        fails { golem.Cancelled, Unknown }
}
```

- `golem.actor_types()` gives every actor type of the environment, as `golem.ActorType`; `golem.actor_type(name)` and `golem.actor_type_of("Stock(\"tea\")")` find one, or give `.None`.
- An `AgentType` has `name()`, `doc()`, `is_ephemeral()`, `component()`, `new_params()`, `method_names()`, `methods()` and `method(name)`.
- A `golem.MethodType` has `name`, `doc`, `prompt`, `params`, `result` and `read_only`. `golem.json_schema_of(m.params)` turns the parameters into a JSON Schema, for example for a language model.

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

```shell
golem actor invoke 'Inspector("i")' input_of '"Stock"' '"take"'
```

prints `{"type":"object","properties":{"pieces":{"type":"integer","minimum":0,"maximum":4294967295}},"required":["pieces"],"additionalProperties":false}`.

## JSON calls are checked against the schema

`kind.open(params, options)` opens an actor with a JSON object of the parameters of `new`, and `m.fetch(actor, mut io, params)` calls a method with a JSON object of its parameters:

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

- The SDK checks the JSON against the schema before it calls, and fails with `golem.BadValue`, such as `.parcel.size: expected a list of 3 items`.
- A method that can fail answers `{"ok": ..}` or `{"err": ..}`; one that returns nothing gives `null`. Taking 1 piece answered `{"ok":7}`, taking 100 `{"err":{"left":7}}`.
- The JSON is as described in [Values](./values.md#json-follows-the-schema): 64-bit numbers are strings, and a text with limits is `{"text": ".."}`.
- Values with streams or other handles have no JSON form, and `fetch` refuses such methods before calling.
- `m.call(..)` prepares the call for `start`, and `MethodType.wait` waits for it, as with typed clients.

## Ids can be built and taken apart

- `golem.Remote.bind("", id)` opens any actor by its id; a type name instead of `""` makes sure it is of that type.
- `kind.actor_id(params, phantom)` builds the id for a JSON object of parameters, whether or not the actor exists.
- `golem.parse_actor_id(id)` gives the type name, the parameters as JSON, and the phantom id.
- `kind.set(options, "path", json)` replaces a setting for a new actor, with the value as JSON.
- `golem.Remote.bind_with(type, id, options)` does the same as `bind` with settings from a `golem.NewOptions`, for an actor that may not exist yet. The id decides which phantom it is.

## Actors can be found and looked up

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

`golem actor invoke 'Inspector("finder")' find '"Inspector"'` printed `["Inspector(\"finder\")", 4, true]`: its own id, the four inspectors that existed then, and that `Cart("ana")` exists.

- `golem.self_id()` is the id of the running actor, and `golem.self_metadata()` all that Golem knows about it: status, revision, settings and environment.
- `golem.metadata_of(id)` gives the same for another actor, or `.None`.
- `golem.component_id("app:component")` finds a component by its name.
- `golem.actor_id(component, "Cart(\"ana\")")` builds an id whether or not the actor exists; `golem.existing_actor_id` gives `.None` for one that does not.
- `golem.find_actors(component, queries, precise)` lists the actors of a component. A `golem.ActorQuery` holds conditions that all have to hold: `name`, `status`, `revision`, `created`, `env` and `config`. An actor matches when any query matches; an empty list matches all. `precise: true` asks for the current status, which is slower.

## Trees carry what JSON cannot

`golem.Remote.open_tree(type, args, options)` opens an actor with parameters that are a `golem.core.types.SchemaValueTree` already. `golem.Invocation.of_tree(remote, method, args)` prepares a call with such arguments, and `pending.wait_tree(mut io)` gives the answer as a tree. Unlike JSON, a tree can hold streams and other handles, so this is the way to forward a call whose values the actor does not know at compile time.

For Golem functions, `command.with_defaults(params)` of a `golem.CommandType` fills in the defaults of the arguments that a JSON object leaves out, before a call through JSON.

# Instances

Each agent is one instance of its agent type, named by the parameters of `new`. Golem creates it on its first call; you can also create it ahead, give several agents the same parameters as phantoms, or let every call get a fresh, ephemeral one.

## An agent comes to life with its first call

```shell
golem agent invoke 'Cart("ana")' add '"tea"' 2 450
```

The id `Cart("ana")` is the agent type and the parameters of `new`, in order. Parameters that Golem fills in, such as `golem.Settings<T>`, are left out. An agent type without parameters is called as `Type()`.

The command line does not know Blood's syntax. It prints values in its fallback TypeScript syntax and reads that syntax: `"tea"`, `42`, `["tea", "jam"]`, records as `{ note: "tea", by: 2, tags: ["a"] }`, quantities as `1.5 kg`. The structural form `("tea", 2, [])` that `golem agent invoke --help` offers was refused for a Blood record. A negative number needs `--` before it: `book -- -120`.

## `golem agent new` creates an agent with values of its own

```shell
golem agent new 'Mailer("billing")' --config 'sender="billing@example.com"' --config daily_limit=1 --env REGION=eu
```

`new` runs at once, and the agent waits for calls. `--config` gives [settings](./configuration.md), `--env` environment variables. Both apply only when the agent is created. `golem agent get '<id>'` shows an agent, and `golem agent list` all of them.

## Phantoms share their parameters

A phantom is an agent whose id also has a UUID: `Draft("Offer")[e7e1a6c6-e48f-50ff-b8eb-4dc229817946]`. Many phantoms can have the same parameters, each with its own state, and none of them is `Draft("Offer")`. The agent type needs nothing special:

<!-- snippet: docs/snippets/agents/src/drafts.blood#draft -->
```blood
/// A draft of a letter. Many drafts can have the same title, so each one is a
/// phantom: `Draft("Offer")[a09f61a8-..]`.
@derive(golem.Agent)
pub service Draft {
    fn new(title: str) -> Vec<str>

    /// Adds a paragraph, and returns how many there are.
    fn write(mut state: Vec<str>, text: str) -> u64

    /// Which draft this is: its phantom id, or `.None` for the one that is no phantom.
    fn which(state: Vec<str>) -> Option<std.Uuid> fails { golem.RemoteError }
}
```

Another agent creates a phantom with `golem.NewOptions.phantom`. `golem.new_uuid()` makes a new id; Golem records it, so it stays the same in recovery:

<!-- snippet: docs/snippets/agents/src/drafts.blood#new-phantom -->
```blood
fn start_draft(
    mut cx: golem.Cx<u32>,
    title: str,
    text: str,
) -> str needs { golem.Api } fails { golem.Cancelled, golem.RemoteError } {
    // A new id makes a new agent, even though the title is the same.
    let options = golem.NewOptions.new().phantom(golem.new_uuid())
    let draft = Draft.Client.new_call(move options, title)?
    defer Draft.Client.close(move draft)

    // Every call that starts tells which agent it went to.
    let call = draft.write_call(text).start()
    defer golem.Pending.close(move call)
    let id = call.info().agent
    let _ = call.wait(mut cx.io)?

    cx.with_state { mut started => started = started + 1 }
    id
}
```

`start` with the same title twice made `Draft("Offer")[e7e1a6c6-..]` and `Draft("Offer")[8a78f9bb-..]`. A client opened with the same id later, by `NewOptions.phantom(id)` or by the whole id with `bind`, reaches the same agent:

<!-- snippet: docs/snippets/agents/src/drafts.blood#bind -->
```blood
fn add(mut cx: golem.Cx<u32>, id: str, text: str) -> u64 fails { golem.Cancelled, golem.RemoteError } {
    // `bind` takes an id such as `Draft("Offer")[a09f61a8-..]`, phantom or not.
    let draft = Draft.Client.bind(id)?
    defer Draft.Client.close(move draft)
    draft.write(mut cx.io, text)?
}
```

Inside the agent, `golem.phantom_id()` gives its own id, or `.None`:

<!-- snippet: docs/snippets/agents/src/drafts.blood#phantom-id -->
```blood
fn which(state: Vec<str>) -> Option<std.Uuid> fails { golem.RemoteError } {
    golem.phantom_id() catch { _ => fail golem.RemoteError.Internal("Golem does not say who this is") }
}
```

Over HTTP, `@golem.Agent(mount: .., phantom: true)` gives every request a new phantom, and `phantom_id: "{copy}"` or `phantom_id: "?copy"` lets a request name one by a part of the path or a query parameter.

## Ephemeral agents start fresh for every call

`@golem.Agent(ephemeral: true)` makes Golem run `new`, then the method, and then forget the agent. Each call is a phantom of its own that cannot be reached again:

<!-- snippet: docs/snippets/agents/src/prices.blood#ephemeral -->
```blood
/// Writes prices for people: `Prices("EUR")`. It keeps nothing between calls.
@derive(golem.Agent)
@golem.Agent(ephemeral: true)
pub service Prices {
    fn new(currency: str) -> PriceTag

    /// A price in cents as text, such as `4.50 EUR`.
    fn show(state: PriceTag, cents: u64) -> str

    /// Counts its calls. It always answers 1, because each call starts anew.
    fn calls(mut state: PriceTag) -> u32
}

/// What an ephemeral agent has during one call.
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

`golem agent invoke 'Prices("EUR")' calls` answers `1` however often it runs. An ephemeral agent may not have read-only methods (`an ephemeral agent has no read-only methods`) or snapshots (`an ephemeral agent has no snapshots`). An ephemeral agent may wait at most one minute at a time (`ephemeral_max_sleep` of the server): a `golem.sleep` of 20 seconds worked, one of 75 seconds failed with `Ephemeral sleep too long`. Use one for converters and request handlers that keep nothing; keep the default, durable agents for anything where one call depends on an earlier one.

## Agents stay until they are deleted

Agents, phantoms and copies made by `golem.fork()` stay with their state after their work. `golem agent delete '<id>'` removes one, with its log.

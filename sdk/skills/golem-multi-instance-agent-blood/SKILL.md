---
name: golem-multi-instance-agent-blood
description: Creates and reaches several agents with the same constructor parameters in a Blood Golem application, by phantom ids with `golem.NewOptions.phantom`, `Client.bind` and `golem.phantom_id()`. Use when the user needs many independent agents with equal parameters, asks about phantom agents or phantom ids, or wants to find a phantom again later.
---

# Phantom agents in Blood

The parameters of `new` are an agent's identity: `Draft("Offer")` is always the same agent. A phantom adds a UUID to that identity, so `Draft("Offer")[e7e1a6c6-..]` and `Draft("Offer")[8a78f9bb-..]` are two agents with their own state, and both differ from `Draft("Offer")`. A phantom of a durable agent is durable like any other.

The agent type itself needs nothing special:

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

## Creating one

There is no `new_phantom`. Pass `golem.NewOptions` with a phantom id to `Client.new_call`. `golem.new_uuid()` makes a new id, and the same id later reaches the same phantom again. Keep the agent's id from `info()` of a started call to find it later:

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

`NewOptions` is linear: hand it on with `move`, and `golem.NewOptions.close(move o)` if it is not used.

## Reaching it again

`Client.bind` takes a whole agent id as text, with or without phantom id. It fails with `golem.RemoteError.Refused` when the id names another agent type:

<!-- snippet: docs/snippets/agents/src/drafts.blood#bind -->
```blood
fn add(mut cx: golem.Cx<u32>, id: str, text: str) -> u64 fails { golem.Cancelled, golem.RemoteError } {
    // `bind` takes an id such as `Draft("Offer")[a09f61a8-..]`, phantom or not.
    let draft = Draft.Client.bind(id)?
    defer Draft.Client.close(move draft)
    draft.write(mut cx.io, text)?
}
```

On the command line the id is the same: `golem agent invoke 'Draft("Offer")[e7e1a6c6-e48f-50ff-b8eb-4dc229817946]' write '"third"'`.

## Its own phantom id

`golem.phantom_id()` gives the agent's own phantom id, or `.None` for an agent that is no phantom. It fails with `golem.api.host.AgentOperationError`, which is no `golem.Schema` type:

<!-- snippet: docs/snippets/agents/src/drafts.blood#phantom-id -->
```blood
fn which(state: Vec<str>) -> Option<std.Uuid> fails { golem.RemoteError } {
    golem.phantom_id() catch { _ => fail golem.RemoteError.Internal("Golem does not say who this is") }
}
```

## Over HTTP

`@golem.Agent(mount: .., phantom: true)` gives every request a new phantom. `phantom_id: "{copy}"` (a part of the mount) or `phantom_id: "?copy"` (a query parameter) lets a request choose one; with `phantom_id_optional: true`, a request without it goes to the agent that is no phantom.

## Remember

- An ephemeral agent (see `golem-stateless-agent-blood`) gets a new phantom id for each call; it cannot be reached again.
- `golem.fork()` makes a phantom copy of the running agent: see `golem-parallel-workers-blood`.
- Phantoms stay after the work is done. Delete them with `golem agent delete '<id>'` if their state is not needed.

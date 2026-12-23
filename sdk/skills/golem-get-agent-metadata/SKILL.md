---
name: golem-get-agent-metadata
description: "Shows the status, component revision, environment variables and pending calls of one Golem agent with golem agent get. Use when asked whether an agent exists, is running, idle, suspended, failed or interrupted, which revision it runs, or how many calls wait for it."
---

# Agent metadata with `golem agent get`

```shell
golem agent get 'Shelf("pantry")'
```

The command family is `golem agent`, not `golem actor`. The agent ID is the service name with the arguments of `new`, in the TypeScript syntax that Golem uses for Blood (load `golem-invoke-agent-blood`). Quote it in single quotes.

The output has:

- `Component name` and `Component revision`: the revision changes only through an update (`golem-update-running-agents`), not through a deployment alone.
- `Agent ID`, `Created at`, `Component size`, `Total linear memory size`.
- `Status`: `Running`, `Idle`, `Suspended` (waiting, for example in `golem.sleep`), `Interrupted`, `Retrying`, `Failed` or `Exited`.
- `Retry count`, and `Pending invocation count` when calls wait in the queue.
- Environment variables, the last error and the history of updates, when there are any.

`golem agent get` does not create an agent; `golem agent invoke` does. For many agents at once load `golem-list-and-filter-agents`, and for what an agent did load `golem-debug-agent-history`.

`golem --format json agent get 'Shelf("pantry")'` gives the same as one JSON document (load `golem-cli-structured-output`).

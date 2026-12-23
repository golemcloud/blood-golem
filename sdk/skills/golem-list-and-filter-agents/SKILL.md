---
name: golem-list-and-filter-agents
description: "Lists the agents of a Golem application with golem agent list, filtered by type, name, status, revision or env var. Use when asked which agents exist, how many there are, to find agents by name or state, or to page through many agents."
---

# Listing agents

```shell
golem agent list                       # all durable agents of the application
golem agent list Shelf                 # one agent type
golem agent list --component-name docs-cli:main
```

The table shows component, agent ID, revision, status, pending calls and creation time. The agent type and `--component-name` exclude each other. Only durable agents are listed; `--mode ephemeral` or `--mode all` adds ephemeral ones.

## Filters

`--filter "PROPERTY OP VALUE"`; several filters must all match. Put spaces around the operator: `status=Idle` fails with `Invalid agent filter`.

```shell
golem agent list Shelf --filter 'name like pantry'
golem agent list --filter 'status = Idle' --filter 'revision >= 2'
golem agent list --filter 'env.SHELF_DISTRICT = east'
```

- `name`: `=`, `!=`, `like` (contains), `notlike`, `startswith`. The name is the whole agent ID, such as `Shelf("pantry")`.
- `status`: `Running`, `Idle`, `Suspended`, `Interrupted`, `Retrying`, `Failed`, `Exited`.
- `revision`, `created_at`: `=`, `!=`, `>`, `>=`, `<`, `<=`.
- `env.NAME`: an environment variable of the agent, the one it was created with.

## Many agents

- `--max-count 10` limits the result; the output then has a cursor, which `--scan-cursor` takes for the next page. A cursor needs one component (`--component-name`).
- `--precise` asks every agent for its present status; slower.
- `--refresh` redraws the table until interrupted; text output only.

`golem --format json agent list` gives one document with `$type: "agent.list"` and a list `agents`, with fields such as `agentId`, `componentRevision`, `status` and the agent's env (load `golem-cli-structured-output`).

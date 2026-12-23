---
name: golem-list-and-filter-agents
description: "Lists the actors (agents) of a Golem application with golem actor list, filtered by type, name, status, revision or env var. Use when asked which actors exist, how many there are, to find actors by name or state, or to page through many actors."
---

# Listing actors

```shell
golem actor list                       # all durable actors of the application
golem actor list Shelf                 # one actor type
golem actor list --component-name docs-cli:main
```

The table shows component, actor ID, revision, status, pending calls and creation time. The actor type and `--component-name` exclude each other. Only durable actors are listed; `--mode ephemeral` or `--mode all` adds ephemeral ones.

## Filters

`--filter "PROPERTY OP VALUE"`; several filters must all match. Put spaces around the operator: `status=Idle` fails with `Invalid agent filter`.

```shell
golem actor list Shelf --filter 'name like pantry'
golem actor list --filter 'status = Idle' --filter 'revision >= 2'
golem actor list --filter 'env.SHELF_DISTRICT = east'
```

- `name`: `=`, `!=`, `like` (contains), `notlike`, `startswith`. The name is the whole actor ID, such as `Shelf("pantry")`.
- `status`: `Running`, `Idle`, `Suspended`, `Interrupted`, `Retrying`, `Failed`, `Exited`.
- `revision`, `created_at`: `=`, `!=`, `>`, `>=`, `<`, `<=`.
- `env.NAME`: an environment variable of the actor, the one it was created with.

## Many actors

- `--max-count 10` limits the result; the output then has a cursor, which `--scan-cursor` takes for the next page. A cursor needs one component (`--component-name`).
- `--precise` asks every actor for its present status; slower.
- `--refresh` redraws the table until interrupted; text output only.

`golem --format json actor list` gives one document with `$type: "agent.list"` and a list `agents`, with fields such as `agentId`, `componentRevision`, `status` and the actor's env (load `golem-cli-structured-output`).

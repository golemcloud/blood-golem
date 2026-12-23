# Deploy and update

`golem deploy` builds your components, uploads them and publishes their routes in one step. Agents that exist already keep their code until you update them, and how you update them decides whether they keep their state.

```shell
golem deploy --yes
```

## A deployment is one revision of the environment

Each deployment that changes something gets a new revision: the component revisions, HTTP and MCP deployments of the environment at that moment. A deployment without changes prints `Deployment: no changes required [UP-TO-DATE]` and creates nothing.

The environment is `local` unless you pick another with `-E NAME` (`-C` for `cloud`). Environments are defined in `golem.yaml`:

```yaml
environments:
  local:
    server: local
  cloud:
    server: cloud
```

`--plan` shows what a deployment would change, without applying it.

## Calling agents

```shell
golem agent invoke 'Shelf("pantry")' take '"tea"' 1
```

The agent ID is the agent type, which is the Blood service name, with the arguments of `new`. Golem has no syntax for Blood values, so the CLI uses TypeScript literals for arguments and results:

| Blood | Argument |
|---|---|
| `str` | `'"tea"'` |
| `u32`, `i32`, `u64` | `1`, `-18` |
| `Vec<str>` | `'["tea", "rice"]'` |
| `Option<str>` | `'"garden"'`, or `undefined` for `.None` |
| enum case `Keep.Dry` | `'{ tag: "Dry" }'` |
| enum case `Keep.Frozen { below: -18 }` | `'{ tag: "Frozen", value: { below: -18 } }'` |
| struct `Item` | `'{ name: "tea", count: 3, keep: { tag: "Dry" }, note: undefined }'` |

::: warning Every field, double quotes
A struct argument must name every field: leaving out an `Option` field fails with `could not parse value`. Strings take double quotes only. The structural form that `golem agent invoke --help` suggests does not parse for Blood components.
:::

A method with `fails { .. }` returns `{ ok: 2 }` or `{ error: { name: "tea", left: 0 } }`. Other useful flags: `-n` hides the log stream, `-t` returns at once, `-i KEY` sets the idempotency key, and `--trigger --schedule-at 2027-03-15T10:30:00Z` runs the call later.

## Existing agents keep their revision

After a deployment, new agents run the new code; agents created before run the old code. `golem agent get 'Shelf("pantry")'` shows `Component revision`. Choose what happens to the old ones with one flag:

| Flag | Existing agents | State |
|---|---|---|
| none | stay on their revision | kept |
| `--update-agents automatic` | replay their history with the new code | rebuilt by the new code |
| `--update-agents manual` | save a snapshot with the old code, load it with the new | taken from the snapshot |
| `--redeploy-agents` | deleted and created again with the same ID | lost |
| `--reset` | deleted; created again at their next call | lost |

## Automatic updates replay the history

```shell
golem deploy --yes --update-agents automatic
```

Golem restarts each agent on the new revision and runs its recorded calls again with the new code, using the recorded answers of host calls. New methods, and new state fields with defaults, work this way. The state is what the new code computes: a field `steps` that the new `add` increments counts the old calls too.

## Manual updates need snapshots in the old code

```shell
golem deploy --yes --update-agents manual
```

The old revision saves the state, the JSON of the state type, and the new revision loads it. This works only if the old code takes snapshots:

```text
@golem.Agent(mount: "/counters/{name}", snapshot: "default")
```

Without that setting the update fails with `Counter does not save snapshots`, and the agents stay where they are. Since the setting must be in the revision that agents leave, add it before you need it. New fields need defaults so that the old JSON still loads, for example `pub steps: u64 = 0`.

## Rollback goes back to an earlier deployment

```shell
golem deploy --revision 99           # lists the deployments, then fails
golem deploy --yes --revision 4
```

A rollback builds and uploads nothing. Existing agents keep their revision unless you add an update flag. A later `golem deploy --yes` deploys the code on disk again. A `version:` in `golem.yaml` labels deployments, and `golem deploy --version LABEL` rolls back by label:

```yaml
version: "0.2.0"
```

`version: { git: { tagPattern: "v*", hashFallback: true } }` takes the label from Git tags instead, such as `v1.0.0-1-gaa32ece`.

## Configuration that changes with the environment

Env vars, initial files and plugins are set in `golem.yaml`, per agent type or component. `{{ VAR }}` takes a value from the shell at deployment:

```yaml
agents:
  Shelf:
    env:
      SHELF_DISTRICT: "{{ PANTRY_DISTRICT }}"
    files:
      - sourcePath: ./files/rules.txt
        targetPath: /data/rules.txt
        permissions: read-only
```

An agent keeps the env vars and files it was created with. After changing them, only new agents see the new values; `--redeploy-agents` recreates the old ones.

## After the deployment

- `golem agent-type list` shows the agent types that the server knows.
- `golem agent list` shows the agents, with their revisions and status.
- `golem agent oplog 'Shelf("pantry")'` shows what one agent did, `golem agent stream` its log as it happens.
- `curl http://my-shop.localhost:9006/openapi.yaml` describes the HTTP routes.

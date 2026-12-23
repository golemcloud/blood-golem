---
name: golem-update-running-agents
description: "Moves existing Blood agents to a new component revision, automatically by replay or manually through a snapshot. Use when existing agents should run new code after a deployment, when asked to upgrade, migrate or update running agents, or when an update fails."
---

# Updating running agents

A deployment does not touch existing agents: they stay on the revision they were created with (`Component revision` in `golem agent get`). New agents get the new revision. To move old ones, pick a mode.

## Automatic: replay with the new code

```shell
golem deploy --yes --update-agents automatic
```

Golem restarts each agent on the new revision and replays its oplog with the new Blood code. This works when the new code makes the same host calls in the same order for the old calls: new methods, new fields with defaults, changed logic that old calls did not reach. The state comes from running the new code, so a new field that old calls fill (a counter of steps, say) gets the values the new code computes for them.

## Manual: through a snapshot

```shell
golem deploy --yes --update-agents manual
```

The old revision saves the agent's state as a snapshot, and the new revision loads it. For Blood that is the JSON of the state type (`@derive(std.Json)`). Use it when replay would diverge. Two conditions, both seen with Golem 1.6.5:

- The old revision must take snapshots: `@golem.Agent(snapshot: "default")` (or `"every 10"`, `"every 5m"`, or `custom_snapshot: true` with a `golem.Snapshot` state). Without it the update fails with `Counter does not save snapshots`, and the agent stays on its revision. Set the option before the first deployment that agents will need to leave.
- The new state type must read the old JSON. Give new fields a default: `pub struct State { pub total: u64, pub steps: u64 = 0 }`.

## Other ways to start an update

```shell
golem agent update 'Counter("first")' automatic          # one agent, to the current revision
golem agent update 'Counter("first")' manual 4 --await   # to revision 4, and wait
golem component update-agents my-shop:main --await
golem update-agents --update-mode manual --await         # every component of the application
```

`--disable-wakeup` leaves suspended agents alone until they wake. An agent that is at the target revision already gets `Worker is already at the target version`.

With Golem 1.6.5, `golem component update-agents` and `golem update-agents` refused in one test application with `Component my-shop:main is not deployed!` although it was (that application had component presets and a second environment). `golem deploy --update-agents ...` and `golem agent update` worked there.

## Checking the result

The deployment prints `Agent update to revision N succeeded` for each agent, or the error. Afterwards `golem agent get` shows the new `Component revision`, and `golem agent oplog` has `SUCCESSFUL UPDATE` or `FAILED UPDATE`. After a failed update the agent keeps working on its old revision; calls to methods that only the new code has fail with `The requested method name ... was not found`.

When the state does not matter, `--redeploy-agents` or `--reset` are simpler (load `golem-redeploy-agents`).

---
name: golem-update-running-agents
description: "Moves existing Blood actors (agents) to a new component revision, automatically by replay or manually through a snapshot. Use when existing actors should run new code after a deployment, when asked to upgrade, migrate or update running actors, or when an update fails."
---

# Updating running actors

A deployment does not touch existing actors: they stay on the revision they were created with (`Component revision` in `golem actor get`). New actors get the new revision. To move old ones, pick a mode.

## Automatic: replay with the new code

```shell
golem deploy --yes --update-actors automatic
```

Golem restarts each actor on the new revision and replays its oplog with the new Blood code. This works when the new code makes the same host calls in the same order for the old calls: new methods, new fields with defaults, changed logic that old calls did not reach. The state comes from running the new code, so a new field that old calls fill (a counter of steps, say) gets the values the new code computes for them.

## Manual: through a snapshot

```shell
golem deploy --yes --update-actors manual
```

The old revision saves the actor's state as a snapshot, and the new revision loads it. For Blood that is the JSON of the state type (`@derive(std.Json)`). Use it when replay would diverge. Two conditions, both seen with Golem 1.6.5:

- The old revision must take snapshots: `@golem.Actor(snapshot: "default")` (or `"every 10"`, `"every 5m"`, or `custom_snapshot: true` with a `golem.Snapshot` state). Without it the update fails with `Counter does not save snapshots`, and the actor stays on its revision. Set the option before the first deployment that actors will need to leave.
- The new state type must read the old JSON. Give new fields a default: `pub struct State { pub total: u64, pub steps: u64 = 0 }`.

## Other ways to start an update

```shell
golem actor update 'Counter("first")' automatic          # one actor, to the current revision
golem actor update 'Counter("first")' manual 4 --await   # to revision 4, and wait
golem component update-actors my-shop:main --await
golem update-actors --update-mode manual --await         # every component of the application
```

`--disable-wakeup` leaves suspended actors alone until they wake. An actor that is at the target revision already gets `Worker is already at the target version`.

With Golem 1.6.5, `golem component update-actors` and `golem update-actors` refused in one test application with `Component my-shop:main is not deployed!` although it was (that application had component presets and a second environment). `golem deploy --update-actors ...` and `golem actor update` worked there.

## Checking the result

The deployment prints `Agent update to revision N succeeded` for each actor, or the error. Afterwards `golem actor get` shows the new `Component revision`, and `golem actor oplog` has `SUCCESSFUL UPDATE` or `FAILED UPDATE`. After a failed update the actor keeps working on its old revision; calls to methods that only the new code has fail with `The requested method name ... was not found`.

When the state does not matter, `--redeploy-actors` or `--reset` are simpler (load `golem-redeploy-agents`).

---
name: golem-recurring-task-blood
description: Builds recurring work in a Blood Golem actor (agent) that schedules its own next call: polling, heartbeats, periodic checks, cleanups, and retries with growing pauses. Use when the user asks for a periodic job, a loop that runs every few minutes, a cron-like actor, or backoff in a Blood project.
---

# Recurring tasks in Blood

An actor repeats work by ending each round with a scheduled call of its next round. Each round is a call of its own, so the actor is free in between, and the plan survives crashes.

Do not loop with `golem.sleep` inside one method instead: Golem 1.6 runs one call of an actor at a time, so such a loop keeps every other call to the actor waiting for as long as it runs.

<!-- snippet: docs/snippets/actors/src/restocker.blood#restocker -->
```blood
/// What a restocker remembers.
@derive(std.Json)
pub struct Watch {
    pub sku: str,
    /// Seconds between two checks.
    pub every: u32,
    pub checks: u64,
    /// Checks in a row that could not reach the stock.
    pub failures: u32,
    /// Whether a chain of ticks runs.
    pub running: bool,
    /// The chain that runs. A tick of an older chain does nothing.
    pub round: u64,
}

/// Keeps the stock of one product filled: `Restocker("tea")`.
@derive(golem.Actor)
@golem.Actor(snapshot: "every 20")
pub service Restocker {
    fn new(sku: str) -> Watch

    /// Starts checking every `seconds`, unless a chain runs already.
    fn start(mut state: Watch, seconds: u32) fails { golem.RemoteError }

    /// One check of the chain `round`. It plans the next one before it ends.
    fn tick(mut cx: golem.Cx<Watch>, round: u64) fails { golem.Cancelled, golem.RemoteError }

    /// Ends the chain. A tick that is planned already does nothing.
    fn stop(mut state: Watch)

    /// How many checks there were, and whether a chain runs.
    fn status(state: Watch) -> (u64, bool)
}
```

The next round is a call of the actor to itself, by its own parameters:

<!-- snippet: docs/snippets/actors/src/restocker.blood#next-tick -->
```blood
/// Plans the `tick` of chain `round` of the restocker for `sku`, in `seconds`.
fn plan_tick(sku: str, round: u64, seconds: u32) needs { golem.Api } fails { golem.RemoteError } {
    let me = Restocker.Client.new(sku)?
    defer Restocker.Client.close(move me)

    let when = std.time.Timestamp { ns: golem.now().ns + seconds.to_i64() * 1000000000 }
    golem.Scheduled.close(me.tick_call(round).at(when)?)
}

/// The pause after `failures` failed checks in a row: twice as long after
/// each one, up to an hour.
fn pause(every: u32, failures: u32) -> u32 {
    let seconds = every
    for _ in 0..failures {
        if seconds >= LONGEST_PAUSE / 2 { return LONGEST_PAUSE }
        seconds = seconds * 2
    }
    seconds
}
```

`start` begins a new chain with a new round number, and changes the state only after the first tick is planned:

<!-- snippet: docs/snippets/actors/src/restocker.blood#start -->
```blood
fn start(mut state: Watch, seconds: u32) fails { golem.RemoteError } {
    if state.running { return }

    // A new round number: a tick that `stop` left planned belongs to the old one.
    // The state changes only after planning succeeded, since a change before
    // `fail` would stay.
    let round = state.round + 1
    plan_tick(state.sku, round, seconds)?
    state.round = round
    state.every = seconds
    state.failures = 0
    state.running = true
}
```

Each tick carries the number of its chain, and plans the next one:

<!-- snippet: docs/snippets/actors/src/restocker.blood#tick -->
```blood
fn tick(mut cx: golem.Cx<Watch>, round: u64) fails { golem.Cancelled, golem.RemoteError } {
    let (sku, current) = cx.with_state { mut w => (w.sku.clone(), w.running && w.round == round) }
    if !current { return }

    // The work. A failure to reach the stock counts, and makes the next pause longer.
    let reached = try { refill_if_low(mut cx.io, sku)? } catch {
        golem.Cancelled {} => {
            cx.with_state { mut w => w.running = false }
            fail golem.Cancelled {}
        },
        _ => false,
    }

    let next = cx.with_state { mut w =>
        w.checks = w.checks + 1
        w.failures = if reached { 0 } else { w.failures + 1 }
        pause(w.every, w.failures)
    }

    // Without the next tick the chain ends, so the state has to say so.
    let planned = try plan_tick(sku, round, next)
    if planned is .Err(e) {
        cx.with_state { mut w => w.running = false }
        fail e
    }
}
```

## What to get right

- Give each chain a round number in the state, and pass it to `tick`. A tick whose round is old, or that finds `running` false, does nothing. Then `stop` followed by `start` before the planned tick gives one chain, not two.
- Set `running = true` only after planning succeeded. Set first, a failed `plan_tick` leaves `running` true with nothing planned, and every later `start` does nothing.
- Clear `running` wherever the chain ends: when a tick is cancelled, and when planning the next tick fails. Then pass the failure on; a dropped `golem.RemoteError` ends the chain without a trace.
- Stopping: a `golem.Scheduled` handle does not belong in the state, so `stop` clears `running` and the planned tick ends without planning another. `golem.Scheduled.cancel` can take back a call only in the method that has the handle.
- Backoff: count the failures in a row in the state, reset them after a success, and compute the pause from them with a ceiling, as `pause` does. Test that function with `blood test`.
- The log of the actor grows with every round. `snapshot: "every 20"` lets recovery start from a recent state (`golem-custom-snapshot-blood`); the state then needs `@derive(std.Json)`.
- The local server started a planned call up to about two seconds late, so do not plan rounds closer than a few seconds.

## Check it

```shell
golem actor invoke 'Stock("salt")' take 8
golem actor invoke 'Restocker("salt")' start 2
golem actor invoke 'Restocker("salt")' status
golem actor invoke 'Restocker("salt")' stop
```

A few seconds after `start`, the stock is refilled from 2 to 12 and the first number of `status` counts up; after `stop` it stays, and the second is `false`.

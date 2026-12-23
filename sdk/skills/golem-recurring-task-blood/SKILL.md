---
name: golem-recurring-task-blood
description: Builds recurring work in a Blood Golem agent that schedules its own next call: polling, heartbeats, periodic checks, cleanups, and retries with growing pauses. Use when the user asks for a periodic job, a loop that runs every few minutes, a cron-like agent, or backoff in a Blood project.
---

# Recurring tasks in Blood

An agent repeats work by ending each round with a scheduled call of its next round. Each round is a call of its own, so the agent is free in between, and the plan survives crashes.

Do not loop with `golem.sleep` inside one method instead: Golem 1.6 runs one call of an agent at a time, so such a loop keeps every other call to the agent waiting for as long as it runs.

<!-- snippet: docs/snippets/agents/src/restocker.blood#restocker -->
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
    pub running: bool,
}

/// Keeps the stock of one product filled: `Restocker("tea")`.
@derive(golem.Agent)
@golem.Agent(snapshot: "every 20")
pub service Restocker {
    fn new(sku: str) -> Watch

    /// Starts checking every `seconds`.
    fn start(mut state: Watch, seconds: u32) fails { golem.RemoteError }

    /// One check. It plans the next one before it ends.
    fn tick(mut cx: golem.Cx<Watch>) fails { golem.Cancelled, golem.RemoteError }

    /// Stops after the check that is planned already.
    fn stop(mut state: Watch)

    /// How many checks there were.
    fn checks(state: Watch) -> u64
}
```

The next round is a call of the agent to itself, by its own parameters:

<!-- snippet: docs/snippets/agents/src/restocker.blood#next-tick -->
```blood
/// Plans the next `tick` of the restocker for `sku`, in `seconds`.
fn plan_tick(sku: str, seconds: u32) needs { golem.Api } fails { golem.RemoteError } {
    let me = Restocker.Client.new(sku)?
    defer Restocker.Client.close(move me)

    let when = std.time.Timestamp { ns: golem.now().ns + seconds.to_i64() * 1000000000 }
    golem.Scheduled.close(me.tick_call().at(when)?)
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

<!-- snippet: docs/snippets/agents/src/restocker.blood#tick -->
```blood
fn tick(mut cx: golem.Cx<Watch>) fails { golem.Cancelled, golem.RemoteError } {
    let (sku, running) = cx.with_state { mut w => (w.sku.clone(), w.running) }
    if !running { return }

    // The work. A failure to reach the stock counts, and makes the next pause longer.
    let reached = try { refill_if_low(mut cx.io, sku)? } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        golem.RemoteError.Denied(why) => fail golem.RemoteError.Denied(why),
        _ => false,
    }

    let next = cx.with_state { mut w =>
        w.checks = w.checks + 1
        w.failures = if reached { 0 } else { w.failures + 1 }
        pause(w.every, w.failures)
    }

    // Never drop this failure: without the next tick, the chain ends.
    plan_tick(sku, next)?
}
```

## What to get right

- Pass the failure of `plan_tick` on. A dropped `golem.RemoteError` ends the chain without a trace.
- Stopping: a `golem.Scheduled` handle does not belong in the state, so `stop` clears a flag and the next `tick` ends without planning another. `golem.Scheduled.cancel` can take back a call only in the method that has the handle.
- Plan exactly one next round. `start` checks `running`, so a second `start` does not start a second chain.
- Backoff: count the failures in a row in the state, reset them after a success, and compute the pause from them with a ceiling, as `pause` does. Test that function with `blood test`.
- The log of the agent grows with every round. `snapshot: "every 20"` lets recovery start from a recent state (`golem-custom-snapshot-blood`); the state then needs `@derive(std.Json)`.
- The local server started a planned call up to about two seconds late, so do not plan rounds closer than a few seconds.

## Check it

```shell
golem agent invoke 'Stock("salt")' take 8
golem agent invoke 'Restocker("salt")' start 2
golem agent invoke 'Restocker("salt")' checks
golem agent invoke 'Restocker("salt")' stop
```

A few seconds after `start`, the stock is refilled from 2 to 12 and `checks` counts up; after `stop` it stays.

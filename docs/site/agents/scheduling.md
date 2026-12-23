# Scheduling

Golem can make a call at a later time and keeps that plan through crashes and restarts. An agent schedules calls of other agents or of itself from code, and you can schedule calls from the command line.

## A call can be planned for later

`m_call(args..).at(time)` asks Golem to make the call at `time`, a `std.time.Timestamp`, and returns at once:

<!-- snippet: docs/snippets/agents/src/stock.blood#later -->
```blood
fn restock_later(mut state: Vec<str>, sku: str, pieces: u32, seconds: u32) -> str fails { golem.RemoteError } {
    let stock = Stock.Client.new(sku)?
    defer Stock.Client.close(move stock)

    let when = std.time.Timestamp { ns: golem.now().ns + seconds.to_i64() * 1000000000 }
    let planned = stock.refill_call(pieces).at(when)?

    // Closing the handle leaves the call in place. `golem.Scheduled.cancel`
    // would take it back.
    let key = planned.info().key
    golem.Scheduled.close(move planned)

    state.push("refill ${sku} at ${std.time.format_rfc3339(when)}")
    key
}
```

```shell
golem agent invoke 'Checkout("o2")' restock_later '"rice"' 7 3
golem agent invoke 'Stock("rice")' count 0
```

The first returns the key of the planned call. The stock shows 10 at once and 17 a few seconds later.

- `at` returns a `golem.Scheduled`, a linear handle. `golem.Scheduled.close(move s)` gives up the handle and leaves the call planned; `golem.Scheduled.cancel(move s)` takes the call back if it has not started. `s.info()` has the agent's id and the call's key.
- Take the time from `golem.now()`. Golem records it, so the same time comes back in recovery, and the call is planned once.
- `at` needs no `golem.Io`, so a method with `mut state` can schedule. It fails with `golem.RemoteError` when Golem does not take the call, and always when an argument is a `golem.Stream`.
- Nothing reports the result of a planned call. Make its method safe to run late.
- The local server started planned calls up to about two seconds after their time.

## An agent can repeat work by planning its next call

A recurring task ends each round with a planned call of the next round. Each round is a call of its own, so the agent takes other calls in between. A loop with `golem.sleep` inside one method would not: Golem 1.6 runs one call of an agent at a time, and every other call would wait for the loop.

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
    /// Whether a chain of ticks runs.
    pub running: bool,
    /// The chain that runs. A tick of an older chain does nothing.
    pub round: u64,
}

/// Keeps the stock of one product filled: `Restocker("tea")`.
@derive(golem.Agent)
@golem.Agent(snapshot: "every 20")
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

The next round is a call of the agent to itself. That is no deadlock, because the call only joins the queue:

<!-- snippet: docs/snippets/agents/src/restocker.blood#next-tick -->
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

<!-- snippet: docs/snippets/agents/src/restocker.blood#start -->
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

<!-- snippet: docs/snippets/agents/src/restocker.blood#tick -->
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

- Each chain has a round number in the state, and each `tick` gets it as a parameter. `stop` sets `running` to false; a tick that is planned already then finds it, or finds a newer round after `stop` and `start`, and does nothing. So `stop` followed by `start` before the planned tick still gives one chain. Measured: `stop` and then `start` before the planned tick left one chain, and the stale tick changed nothing.
- `start` sets `running` only after `plan_tick` succeeded. A failure before would leave `running` true with no tick planned, and every later `start` would do nothing.
- Wherever the chain ends, `tick` sets `running` to false: when it is cancelled, and when planning the next tick fails. The failure is then passed on, not dropped.
- That works whatever is planned already, without keeping a `golem.Scheduled` in the state.
- The pause grows after each failure in a row and has a ceiling. `pause` is a plain function, so `blood test` checks it.
- Every round adds to the agent's log. `snapshot: "every 20"` lets recovery start from a recent state; see [State and updates](./state-and-updates.md#snapshots-save-the-state-as-json).

```shell
golem agent invoke 'Stock("salt")' take 8
golem agent invoke 'Restocker("salt")' start 2
golem agent invoke 'Restocker("salt")' status
golem agent invoke 'Restocker("salt")' stop
```

A few seconds after `start`, the stock is back from 2 to 12, and `status` counts the rounds until `stop`, then shows `false`.

## The command line can schedule calls

```shell
at=$(date -u -d '+4 seconds' +%Y-%m-%dT%H:%M:%SZ)
golem agent invoke --trigger --schedule-at "$at" 'Stock("oil")' refill 1
```

`--schedule-at` takes an RFC 3339 time with a zone, such as `2026-12-24T08:00:00Z` or `2026-12-24T09:00:00+01:00`, and needs `--trigger`: the command returns at once with `Triggered invocation`. `date -d` is GNU date. With `-i KEY`, repeating the command does not plan the call twice: two identical commands with `-i gin-1` refilled once.

`golem agent oplog 'Stock("oil")'` shows the call as `ENQUEUED INVOCATION refill` and then `INVOKE refill`.

`--trigger` without `--schedule-at` sends a call at once without waiting for it, as `trigger()` does in code; see [Calling](./calling.md#a-trigger-sends-a-call-without-waiting).

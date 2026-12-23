---
name: golem-test-crash-recovery
description: "Tests that a Blood actor (agent) survives a crash with golem actor simulate-crash. Use when asked to prove durability, test crash recovery, kill or crash an actor on purpose, or check that state and in-progress calls come back after a failure."
---

# Testing crash recovery

```shell
golem actor invoke 'Shelf("pantry")' put '{ name: "tea", count: 3, keep: { tag: "Dry" }, note: undefined }'
golem actor simulate-crash 'Shelf("pantry")'
golem actor invoke 'Shelf("pantry")' find '"tea"'
```

`simulate-crash` drops the actor's memory. Golem then rebuilds the actor by replaying its oplog: it runs the Blood code again and feeds it the recorded results of host calls instead of making them again. The last call must show the state from before the crash.

What to check:

- The state that `new` returned and the methods changed is back. In Blood it lives in the state parameter (`mut state: Stock`) or in `golem.Cx`; nothing else survives except files and the oplog.
- A call that waits (for example in `golem.sleep`) and is crashed while waiting finishes after the replay. Trigger it with `golem actor invoke -t`, crash it, then watch `golem actor get` go back to `Idle`, and `golem actor oplog` end with `INVOKE COMPLETED`.
- `golem actor get` shows `Status: Idle` and `Retry count: 0` afterwards. For any other status, `golem actor get` shows the last error; load `golem-debug-agent-history`.

Replay repeats the Blood code, so code must be deterministic between host calls. Time, random numbers, HTTP calls and files go through Golem (`golem.Machine`, the SDK's host libraries) and are replayed from the oplog; a value computed from something outside Golem is not.

`blood test` cannot simulate a crash. Run these checks against a server; load `golem-integration-test-setup` for a server of its own.

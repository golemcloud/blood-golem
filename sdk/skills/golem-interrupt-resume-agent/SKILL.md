---
name: golem-interrupt-resume-agent
description: "Interrupts a running Golem agent and resumes it later with golem agent interrupt and golem agent resume. Use when asked to pause, stop, halt or continue an agent, or to stop a long or stuck call without deleting the agent."
---

# Interrupting and resuming an agent

```shell
golem agent interrupt 'Shelf("pantry")'
golem agent get 'Shelf("pantry")'       # Status: Interrupted
golem agent resume 'Shelf("pantry")'
```

An interrupt stops a `Running`, `Suspended` or `Retrying` agent; its state stays. An `Idle` agent is not changed: its status stays `Idle`, and `resume` reports success.

An interrupt is no lock. The next `golem agent invoke`, HTTP request or call from another agent starts the agent again without `resume`. Stop those callers first when the agent must stay still.

After `resume` the agent goes on where its oplog ends. A call that was in progress runs to its end, because Golem replays it: the work the Blood code had done is not repeated, but code after the point of the interrupt runs.

The agent ID uses the syntax of `golem-invoke-agent-blood`.

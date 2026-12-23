---
name: golem-interrupt-resume-agent
description: "Interrupts a running Golem actor (agent) and resumes it later with golem actor interrupt and golem actor resume. Use when asked to pause, stop, halt or continue an actor, or to stop a long or stuck call without deleting the actor."
---

# Interrupting and resuming an actor

```shell
golem actor interrupt 'Shelf("pantry")'
golem actor get 'Shelf("pantry")'       # Status: Interrupted
golem actor resume 'Shelf("pantry")'
```

An interrupt stops a `Running`, `Suspended` or `Retrying` actor; its state stays. An `Idle` actor is not changed: its status stays `Idle`, and `resume` reports success.

An interrupt is no lock. The next `golem actor invoke`, HTTP request or call from another actor starts the actor again without `resume`. Stop those callers first when the actor must stay still.

After `resume` the actor goes on where its oplog ends. A call that was in progress runs to its end, because Golem replays it: the work the Blood code had done is not repeated, but code after the point of the interrupt runs.

The actor ID uses the syntax of `golem-invoke-agent-blood`.

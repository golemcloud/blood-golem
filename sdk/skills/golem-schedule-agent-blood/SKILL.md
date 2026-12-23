---
name: golem-schedule-agent-blood
description: Schedules a method call of an actor (agent) of a Blood Golem application for a later time from the command line, with `golem actor invoke --trigger --schedule-at`. Use when asked to schedule, delay or plan an actor invocation from the shell, such as a report tomorrow morning.
---

# Scheduling a call with `golem actor invoke --schedule-at`

```shell
golem actor invoke --trigger --schedule-at 2026-12-24T08:00:00Z 'Stock("oil")' refill 1
```

`--schedule-at` needs `--trigger`: the CLI returns at once with `Triggered invocation`, and Golem runs the call at that time, in the actor's turn. Nothing reports its result. The time is RFC 3339 with a zone: `2026-12-24T08:00:00Z` or `2026-12-24T09:00:00+01:00`.

A time a few seconds from now, with POSIX tools:

```shell
at=$(date -u -d '+4 seconds' +%Y-%m-%dT%H:%M:%SZ)
golem actor invoke --trigger --schedule-at "$at" 'Stock("oil")' refill 1
```

`date -d` is GNU date.

- Arguments are written as for any `golem actor invoke`: see `golem-trigger-agent-blood`.
- With `-i KEY`, retrying the command does not schedule the call twice: two identical commands with `-i gin-1` refilled once.
- The local server started such calls up to about two seconds after their time.
- To see that it ran, look at `golem actor oplog 'Stock("oil")'`: it shows `ENQUEUED INVOCATION refill`, then `INVOKE refill`.

Scheduling from code, with `client.m_call(..).at(time)`, is in `golem-schedule-future-call-blood`, and an actor that schedules itself again and again in `golem-recurring-task-blood`.

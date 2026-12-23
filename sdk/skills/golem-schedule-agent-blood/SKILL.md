---
name: golem-schedule-agent-blood
description: Schedules a method call of an agent of a Blood Golem application for a later time from the command line, with `golem agent invoke --trigger --schedule-at`. Use when asked to schedule, delay or plan an agent invocation from the shell, such as a report tomorrow morning.
---

# Scheduling a call with `golem agent invoke --schedule-at`

```shell
golem agent invoke --trigger --schedule-at 2026-12-24T08:00:00Z 'Stock("oil")' refill 1
```

`--schedule-at` needs `--trigger`: the CLI returns at once with `Triggered invocation`, and Golem runs the call at that time, in the agent's turn. Nothing reports its result. The time is RFC 3339 with a zone: `2026-12-24T08:00:00Z` or `2026-12-24T09:00:00+01:00`.

A time a few seconds from now, with POSIX tools:

```shell
at=$(date -u -d '+4 seconds' +%Y-%m-%dT%H:%M:%SZ)
golem agent invoke --trigger --schedule-at "$at" 'Stock("oil")' refill 1
```

`date -d` is GNU date.

- Arguments are written as for any `golem agent invoke`: see `golem-trigger-agent-blood`.
- With `-i KEY`, retrying the command does not schedule the call twice: two identical commands with `-i gin-1` refilled once.
- The local server started such calls up to about two seconds after their time.
- To see that it ran, look at `golem agent oplog 'Stock("oil")'`: it shows `ENQUEUED INVOCATION refill`, then `INVOKE refill`.

Scheduling from code, with `client.m_call(..).at(time)`, is in `golem-schedule-future-call-blood`, and an agent that schedules itself again and again in `golem-recurring-task-blood`.

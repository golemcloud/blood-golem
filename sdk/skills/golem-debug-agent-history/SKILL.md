---
name: golem-debug-agent-history
description: "Reads and searches the oplog of a Golem actor (agent) with golem actor oplog to find out what it did. Use when asked what happened to an actor, which calls it got with which arguments, why it failed or behaves oddly, or to find an oplog index for a revert."
---

# Reading an actor's history

Golem records everything an actor does in its oplog: calls with their arguments and results, log lines, host calls, crashes, updates. Replay after a crash reads the same log.

```shell
golem actor oplog 'Shelf("pantry")'                  # everything
golem actor oplog 'Shelf("pantry")' --from 60        # from index 60 on
golem actor oplog 'Shelf("pantry")' --query take     # search
```

`--from` and `--query` exclude each other. The query is Lucene syntax, run on the server: `'error'`, `'invoke AND take'`, `'/timeout|throttle/'`.

Each entry starts with its index, then the kind and fields. Arguments and results are shown in the TypeScript syntax that the CLI uses for Blood:

```text
#00064:
          owner:             agent
INVOKE take
          idempotency key:   e7fdaea0-3ac6-4159-bdb7-8389b7abf830
          input:
            { name: "tea", count: 9 }
#00065:
LOG
          level:             Warn
          message:           not enough item=tea left=2
#00066:
INVOKE COMPLETED (method)
          output:
            err({ name: "tea", left: 2 })
```

Entries that help with Blood actors:

- `INVOKE` and `INVOKE COMPLETED`: a method call. `initialize` is `new`. A failure (`fails { .. }`) is a completed call with `err(..)`, not an error of the actor.
- `ENQUEUED INVOCATION` and `CANCEL INVOCATION`: queued and cancelled calls.
- `LOG`: `std.Log` lines, also `debug` ones that the call's stream does not show.
- `SUSPEND`, `INTERRUPTED`, `RESTART`: waits, interrupts and restarts.
- `ENQUEUED UPDATE`, `SUCCESSFUL UPDATE`, `FAILED UPDATE`, `ENQUEUED MANUAL UPDATE`: updates of the component revision.

Two viewers for long logs: `--serve` opens an HTML viewer in the browser that loads pages from the server, and `--html FILE` writes one file with the selected entries.

`golem --format json actor oplog ...` writes one document per entry (`$type: "agent.oplog"`). For the current status alone, load `golem-get-agent-metadata`; to go back to an index, load `golem-undo-agent-state`.

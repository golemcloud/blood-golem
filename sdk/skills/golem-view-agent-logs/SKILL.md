---
name: golem-view-agent-logs
description: "Shows the log, standard output and standard error of Blood actors (agents), live during a call or with golem actor stream. Use when asked to see, tail, follow, watch or debug the logs or printed output of an actor, or why a std.Log line does not show."
---

# Viewing actor logs

A Blood actor logs with `std.Log` (`std.Log.info("put", [.Str("item", name)])`) and prints with `std.sys.Stdio`. Both reach Golem only through `golem.Machine`, which the template provides in `src/main.blood`; the layer of the actor must list `std.Log` or `std.sys.Stdio` in its `needs`.

## During a call

`golem actor invoke` streams the actor's lines while the call runs:

```text
[2026-12-23T19:23:45.515Z] [INVOKE  ] STARTED  put (61cbfa9b-...)
[2026-12-23T19:23:45.516Z] [INFO    ] [] put item=tea count=1
[2026-12-23T19:23:45.522Z] [INVOKE  ] FINISHED put (61cbfa9b-...)
```

The `[]` is the context of the line: the target of `std.Log.log(.Error, "sensors", msg)` shows as `[sensors]`, and `std.Log.info` has none. Fields follow the message as `key=value`. Output of `std.sys.Stdio` shows as `[STDOUT  ]` and `[STDERR  ]`.

`std.Log.debug` lines do not show in the stream of `golem actor invoke`, but they are in the oplog (`LOG` entries with `level: Debug`).

- `-n`, `--no-stream`: only the result.
- `--logs-only`: only the actor's lines, no `INVOKE` and `STREAM` markers.
- `--stream-no-timestamp`, `--stream-no-log-level`: shorter text lines.

## Following an actor

```shell
golem actor stream 'Shelf("pantry")'
```

It connects to the actor and prints its lines as they come, also for calls that others make (HTTP, other actors, triggered calls). It first prints recent lines, and keeps running until interrupted. The same three flags work.

## Afterwards

Log lines are also entries of the oplog: `golem actor oplog 'Shelf("pantry")' --query 'not enough'` finds them later (load `golem-debug-agent-history`).

## Structured output

With `--format json`, `golem actor stream` writes one JSON document per line, each with `$type: "agent.stream"`; branch on the field `kind` instead of reading the text. Load `golem-cli-structured-output`.

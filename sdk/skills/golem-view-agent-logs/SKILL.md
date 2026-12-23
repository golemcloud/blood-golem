---
name: golem-view-agent-logs
description: "Shows the log, standard output and standard error of Blood agents, live during a call or with golem agent stream. Use when asked to see, tail, follow, watch or debug the logs or printed output of an agent, or why a std.Log line does not show."
---

# Viewing agent logs

A Blood agent logs with `std.Log` (`std.Log.info("put", [.Str("item", name)])`) and prints with `std.sys.Stdio`. Both reach Golem only through `golem.Machine`, which the template provides in `src/main.blood`; the layer of the agent must list `std.Log` or `std.sys.Stdio` in its `needs`.

## During a call

`golem agent invoke` streams the agent's lines while the call runs:

```text
[2026-12-23T19:23:45.515Z] [INVOKE  ] STARTED  put (61cbfa9b-...)
[2026-12-23T19:23:45.516Z] [INFO    ] [] put item=tea count=1
[2026-12-23T19:23:45.522Z] [INVOKE  ] FINISHED put (61cbfa9b-...)
```

The `[]` is the context of the line: the target of `std.Log.log(.Error, "sensors", msg)` shows as `[sensors]`, and `std.Log.info` has none. Fields follow the message as `key=value`. Output of `std.sys.Stdio` shows as `[STDOUT  ]` and `[STDERR  ]`.

`std.Log.debug` lines do not show in the stream of `golem agent invoke`, but they are in the oplog (`LOG` entries with `level: Debug`).

- `-n`, `--no-stream`: only the result.
- `--logs-only`: only the agent's lines, no `INVOKE` and `STREAM` markers.
- `--stream-no-timestamp`, `--stream-no-log-level`: shorter text lines.

## Following an agent

```shell
golem agent stream 'Shelf("pantry")'
```

It connects to the agent and prints its lines as they come, also for calls that others make (HTTP, other agents, triggered calls). It first prints recent lines, and keeps running until interrupted. The same three flags work.

## Afterwards

Log lines are also entries of the oplog: `golem agent oplog 'Shelf("pantry")' --query 'not enough'` finds them later (load `golem-debug-agent-history`).

## Structured output

With `--format json`, `golem agent stream` writes one JSON document per line, each with `$type: "agent.stream"`; branch on the field `kind` instead of reading the text. Load `golem-cli-structured-output`.

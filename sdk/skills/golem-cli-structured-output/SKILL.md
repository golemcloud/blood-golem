---
name: golem-cli-structured-output
description: "Makes the golem CLI print JSON, YAML or TOON for scripts and coding agents, and explains how to parse it, including the result of a call to a Blood actor (agent). Use when writing a script, test or tool that reads golem output, or when asked for machine-readable output of actor list, invoke, oplog or deploy."
---

# Structured output of the golem CLI

The global flag `--format` (`-F`) goes before the command:

```shell
golem --format json actor list
golem --format json actor invoke -n 'Shelf("pantry")' take '"tea"' 0
golem --format toon actor get 'Shelf("pantry")'
```

Formats: `json`, `pretty-json`, `yaml`, `pretty-yaml`, `toon`, `text`. Parse stdout only; progress and messages go to stderr.

## Every document has `$type`

Branch on it before reading other fields: `agent.list`, `agent.get`, `agent.invoke`, `agent.stream`, `agent.oplog`, `deploy`, `plugin.list`, and more. `golem output-schema --types` lists them all, and `golem output-schema --type agent.invoke` prints the JSON Schema of one, with `x-golem-command` and `x-golem-output-mode` (`single`, `stream` or `multi-document`).

## Results of Blood actors

`agent.invoke` has three fields for the result:

```json
{"$type":"agent.invoke","idempotencyKey":"f6f1f7ce-...","result":"{ ok: 1 }",
 "resultFormat":"fallback TypeScript syntax",
 "resultJson":{"graph":{...},"value":{"kind":"result","value":{"tag":"ok","value":{"kind":"u32","value":1}}}}}
```

- `result` is the text that the text mode prints, in TypeScript syntax, because Golem has no Blood syntax.
- `resultJson.value` is the typed value: each node has `kind` (`u32`, `string`, `record`, `variant`, `option`, `result`, ...) and `value`. Read this one in programs.
- `resultJson.graph` describes the types, with the doc comments of the Blood code.

A method with `fails { .. }` gives `kind: "result"` with `tag: "ok"` or `tag: "err"`; the CLI exits with 0 for both.

## Several documents

- Without `-n`, `actor invoke` also prints the actor's stream as `agent.stream` documents (`kind`: `invocation-started`, `log`, `stdout`, `stderr`, `invocation-finished`, `stream-closed`) before `agent.invoke`.
- `actor stream` and `actor oplog` print one document per event or entry.
- `deploy` can print `deploy.diff`, `deploy.plan` and others before a final `deploy`.

With `json`, each document is one line; read stdout line by line. With `toon`, each document stands between the lines `@toon` and `@end`. `actor list --refresh` works only with text.

## Secrets

Structured output masks secret values unless the global `--show-secrets` is set.

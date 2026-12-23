---
name: golem-agent-reflection
description: "Finds out from outside which actor (agent) types, methods, parameter types and routes a deployed Blood application has, with golem actor-type, golem component get, OpenAPI and MCP listings. Use when asked what an actor offers, which methods and signatures are deployed, to discover actors for a script or tool, or to compare the code with the deployment."
---

# Discovering deployed actors from outside

These commands show what Golem knows about the deployed actors, which is what the Blood derivers wrote into the component: names, doc comments, parameter and result types. Inside an actor, the Blood SDK has its own reflection API for the same data (`golem.actor_types()`, `golem.actor_type("Shelf")`; load `golem-agent-reflection-blood`).

## Actor types

```shell
golem actor-type list            # name, constructor, description of every actor type
golem actor-type get Shelf
```

The constructor shows in TypeScript notation: `Shelf(name: string)`. The description is the doc comment of the Blood service.

## Methods and their types

```shell
golem component get docs-cli:main
```

lists per actor type the methods with their signatures, also in TypeScript notation (`Shelf.take(item: string, count: number) -> Result<number, Short>`), and per actor type the env vars, initial files and permissions from `golem.yaml`. `golem --format json component get` has the full schemas (`input_schema`, `output_schema` per method) for programs.

The notation is the CLI's, not Blood's: `Result<number, Short>` is a method with `-> u32 fails { Short }`, `number` covers every integer type, and the JSON schema keeps the exact type (`u32`, `s32`, ...).

## Routes and MCP tools

- `curl http://APP.localhost:9006/openapi.yaml`: the HTTP routes of the deployment, with JSON schemas of bodies and answers, and the doc comments of methods and fields.
- `tools/list` and `resources/templates/list` of the MCP server (load `golem-configure-mcp-server`): the methods as MCP tools with JSON Schema input.

## Values

`golem --format json actor invoke ...` returns `resultJson` with a type graph and the typed value (load `golem-cli-structured-output`). The oplog shows arguments and results of past calls (`golem-debug-agent-history`).

To call actors found this way from a program, load `golem-call-from-external-blood`.

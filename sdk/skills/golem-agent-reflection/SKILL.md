---
name: golem-agent-reflection
description: "Finds out from outside which agent types, methods, parameter types and routes a deployed Blood application has, with golem agent-type, golem component get, OpenAPI and MCP listings. Use when asked what an agent offers, which methods and signatures are deployed, to discover agents for a script or tool, or to compare the code with the deployment."
---

# Discovering deployed agents from outside

These commands show what Golem knows about the deployed agents, which is what the Blood derivers wrote into the component: names, doc comments, parameter and result types. Inside an agent, the Blood SDK has its own reflection API for the same data (`golem.agent_types()`, `golem.agent_type("Shelf")`; load `golem-agent-reflection-blood`).

## Agent types

```shell
golem agent-type list            # name, constructor, description of every agent type
golem agent-type get Shelf
```

The constructor shows in TypeScript notation: `Shelf(name: string)`. The description is the doc comment of the Blood service.

## Methods and their types

```shell
golem component get docs-cli:main
```

lists per agent type the methods with their signatures, also in TypeScript notation (`Shelf.take(item: string, count: number) -> Result<number, Short>`), and per agent type the env vars, initial files and permissions from `golem.yaml`. `golem --format json component get` has the full schemas (`input_schema`, `output_schema` per method) for programs.

The notation is the CLI's, not Blood's: `Result<number, Short>` is a method with `-> u32 fails { Short }`, `number` covers every integer type, and the JSON schema keeps the exact type (`u32`, `s32`, ...).

## Routes and tools

- `curl http://APP.localhost:9006/openapi.yaml`: the HTTP routes of the deployment, with JSON schemas of bodies and answers, and the doc comments of methods and fields.
- `tools/list` and `resources/templates/list` of the MCP server (load `golem-configure-mcp-server`): the methods as MCP tools with JSON Schema input.

## Values

`golem --format json agent invoke ...` returns `resultJson` with a type graph and the typed value (load `golem-cli-structured-output`). The oplog shows arguments and results of past calls (`golem-debug-agent-history`).

To call agents found this way from a program, load `golem-call-from-external-blood`.

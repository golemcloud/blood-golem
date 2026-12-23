# Install

To write Golem actors in Blood you need four tools: the Golem CLI, the Blood compiler, Clang with LLD, and curl. The script `golem-blood` then creates applications and builds them.

## The tools

| Tool | Why | Where |
|---|---|---|
| `golem` 1.6.6 or a later 1.6 | deploys and calls actors, and runs a local server | [golem.cloud](https://golem.cloud) |
| `blood` 0.0.19 | compiles and tests the Blood code | [Blood: get started](https://github.com/anomalyco/blood#get-started) |
| `clang` 16 or later, `wasm-ld` | Blood uses them to produce WebAssembly | your package manager (`clang`, `lld`); on macOS `brew install llvm lld` |
| `curl` | the first build downloads two WebAssembly tools | your package manager |

The first build downloads Binaryen (`wasm-opt`, `wasm-merge`) and `wasm-tools` once, in fixed versions with checked checksums, into `~/.cache/golem-blood`. To use installed copies instead, set `WASM_OPT` and `WASM_TOOLS` to their paths; `wasm-merge` must lie next to `wasm-opt`.

Node.js and npm are only needed for `golem repl` and for TypeScript clients of your actors.

## Your first application

```shell
curl -fsSL https://raw.githubusercontent.com/golemcloud/blood-golem/main/sdk/golem-blood | sh -s new my-shop
cd my-shop
./golem-blood doctor
```

`new` fetches the SDK, writes the application into `my-shop`, and copies the script into it as `./golem-blood`. `doctor` checks the tools:

```text
ok       golem: golem 1.6.6
ok       blood: blood 0.0.19 (#5e13f0cd, store vintage #c0ae8ad1)
ok       clang: clang version 23.1.7
ok       wasm-ld: LLD 23.1.7
ok       curl: curl 8.24.0 (x86_64-pc-linux-gnu) ...
```

A missing tool shows as `missing`, with where to get it, a Golem that is not a 1.6 as `wrong`, and `doctor` then exits with 1. A Clang that cannot compile for WebAssembly, such as the one of Apple, counts as missing.

## A local Golem

```shell
golem server run
```

This runs all of Golem in one process, in the foreground: start it in another terminal. It serves the CLI on port 9881, HTTP APIs on 9006 and MCP on 9007. If one runs already, use that one.

Continue with [your first application](./first-app.md).

## What the script does

`golem-blood` is a short POSIX shell script that every application keeps a copy of, so that everyone who checks the application out can build it.

| Command | What it does |
|---|---|
| `./golem-blood new DIR` | starts an application |
| `./golem-blood component NAME DIR` | adds a component |
| `./golem-blood add sql` or `add http` | adds the SDK's package for databases or for Blood's HTTP client |
| `./golem-blood doctor` | says which tools are missing |
| `./golem-blood skills` | installs or renews the coding agent skills in `.agents/skills` |
| `./golem-blood update TAG` | moves the application to another release of the SDK |
| `./golem-blood build DIR OUT` | what `golem build` runs for each component |

Everything else, such as the build, comes from the SDK release that `package.lock` names.

::: tip Coding agents
`new` puts skills for coding agents into `.agents/skills` and links `.claude/skills` to them. A coding agent that was running already may need a restart to see them. `AGENTS.md` in the application tells coding agents where to start.
:::

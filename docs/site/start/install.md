# Install

To write Golem actors in Blood you need four tools: the Golem CLI, the Blood compiler, Clang with LLD, and curl. The program `.golem-blood.blood` then creates applications and builds them.

## The tools

| Tool | Why | Where |
|---|---|---|
| `golem` 1.6.6 or a later 1.6 | deploys and calls actors, and runs a local server | [Golem's releases](https://github.com/golemcloud/golem/releases/tag/v1.6.6) |
| `blood` 0.0.19 | compiles and tests the Blood code | [Blood: get started](https://github.com/anomalyco/blood#get-started) |
| `clang` 19 or later, `wasm-ld` | Blood uses them to produce WebAssembly | your package manager (`clang`, `lld`); on macOS `brew install llvm lld` |
| `curl` | the first build downloads two WebAssembly tools | your package manager |

The first build downloads Binaryen (`wasm-opt`, `wasm-merge`) and `wasm-tools` once, in fixed versions with checked checksums, into `~/.cache/golem-blood`. To use installed copies instead, set `WASM_OPT` and `WASM_TOOLS` to their paths; `wasm-merge` must lie next to `wasm-opt`.

Golem is one file. Download the one for your machine, such as `golem-x86_64-unknown-linux-gnu` or `golem-aarch64-apple-darwin`, and put it on the `PATH` as `golem`. The files that start with `golem-cli` are smaller, but have no local server:

```shell
curl -fsSL -o golem https://github.com/golemcloud/golem/releases/download/v1.6.6/golem-x86_64-unknown-linux-gnu
chmod +x golem && mv golem ~/.local/bin/
```

Blood's installer takes the latest release if you do not name one:

```shell
curl -fsSLO https://github.com/anomalyco/blood/raw/HEAD/tools/install/install.sh
sh install.sh --version 0.0.19
export PATH="$HOME/.blood/bin:$PATH"
```

Blood looks for Clang and `wasm-ld` in the usual places of the system, and not on the `PATH`. `BLOOD_CC` and `BLOOD_WASM_LD` choose others. Ubuntu 24.04 needs them, because its packages `clang` and `lld` are version 18, which is too old:

```shell
sudo apt install clang-19 lld-19
export BLOOD_CC=/usr/bin/clang-19 BLOOD_WASM_LD=/usr/bin/wasm-ld-19
```

On macOS install both `llvm` and `lld` from Homebrew, because its `wasm-ld` loads a library of `llvm`. The `clang` on your `PATH` stays the one of Apple, and that is fine.

Node.js and npm are only needed for `golem repl` and for TypeScript clients of your actors.

## Your first application

```shell
curl -fsSLO https://raw.githubusercontent.com/golemcloud/blood-golem/main/sdk/.golem-blood.blood
blood run .golem-blood.blood -- new my-shop
cd my-shop
blood run .golem-blood.blood -- doctor
```

`new` fetches the SDK, writes the application into `my-shop`, and copies the program into it as `.golem-blood.blood`. `doctor` checks the tools:

```text
ok       golem: golem 1.6.6
ok       blood: blood 0.0.19 (#5e13f0cd, store vintage #c0ae8ad1)
ok       curl: curl 8.24.0 (x86_64-pc-linux-gnu) ...
ok       clang and wasm-ld: Blood compiles for WebAssembly
```

A tool that is not there shows as `missing`, with where to get it. A Golem that is not a 1.6 shows as `wrong`. For Clang and `wasm-ld`, `doctor` lets Blood compile a small program, and shows the error if that fails. After `missing` or `wrong` it exits with 1.

## A local Golem

```shell
golem server run
```

This runs all of Golem in one process, in the foreground: start it in another terminal. Wait until it prints that the server is ready, which took 45 seconds on one machine; before that, commands fail with `The Golem server is still starting`. It serves the CLI on port 9881, HTTP APIs on 9006 and MCP on 9007. If one runs already, use that one.

Continue with [your first application](./first-app.md).

## What the program does

`.golem-blood.blood` is a short Blood program that every application keeps a copy of, so that everyone who checks the application out can build it. `blood run` compiles it the first time, in about a second, and then starts it at once. Its name starts with a dot so that `blood check` and `blood test` of the application leave it out.

| Command | What it does |
|---|---|
| `blood run .golem-blood.blood -- new DIR` | starts an application |
| `blood run .golem-blood.blood -- component NAME DIR` | adds a component |
| `blood run .golem-blood.blood -- add sql` or `add http` | adds the SDK's package for databases or for Blood's HTTP client |
| `blood run .golem-blood.blood -- doctor` | says which tools are missing |
| `blood run .golem-blood.blood -- skills` | installs or renews the coding agent skills in `.agents/skills` |
| `blood run .golem-blood.blood -- update TAG` | moves the application to another release of the SDK |
| `blood run .golem-blood.blood -- build DIR OUT` | what `golem build` runs for each component |

Everything else, such as the build, comes from the SDK release that `package.lock` names.

::: tip Coding agents
`new` puts skills for coding agents into `.agents/skills` and links `.claude/skills` to them. A coding agent that was running already may need a restart to see them. `AGENTS.md` in the application tells coding agents where to start.
:::

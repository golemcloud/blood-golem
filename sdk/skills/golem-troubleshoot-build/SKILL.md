---
name: golem-troubleshoot-build
description: "Diagnoses failed builds and deployments of Blood Golem applications by their error messages, and traces golem.yaml settings with manifest-trace. Use when golem build, golem deploy, blood check or blood test fails, when an actor (agent) type is missing after a deployment, or when an env var or config value from golem.yaml does not arrive."
---

# Troubleshooting Blood builds

Lines that start with `blood |` come from `golem-blood build` (Blood, `clang`, `wasm-ld`, WebAssembly tools); `Failed to stage` and `Failed to deploy` come from the Golem server. `blood check` shows compiler errors faster, without Golem.

## Tools

`blood run .golem-blood.blood -- doctor` prints `ok`, `missing` or `wrong` for golem, blood and curl, and for clang and wasm-ld together, by compiling a small program. It exits with 1 when something is missing or wrong (such as a Golem that is not a 1.6).

- `error: expected type` below `getelementptr nuw`: Clang is older than 19. Ubuntu 24.04 has 18 by default; install `clang-19 lld-19` and set `BLOOD_CC=/usr/bin/clang-19 BLOOD_WASM_LD=/usr/bin/wasm-ld-19`. Blood does not look for Clang on the `PATH`.
- `could not start wasm-ld` with `hint: wasm-ld was not found`: install LLD, or set `BLOOD_WASM_LD`.
- `Program 'blood' not found on PATH`: Blood is not on the `PATH` of the shell that runs `golem`.
- `golem-blood: could not download https://github.com/WebAssembly/binaryen/...`: the first build downloads Binaryen and wasm-tools with `curl`. Set `WASM_OPT` and `WASM_TOOLS` to installed copies to skip that.

## Errors in the code

- `missing_provider: layer App needs X, which nothing provides here`: the layer of actor `X` is missing from the last `provide { .. }` in `src/main.blood`. Every actor needs three entries there: in `needs` of `App`, a `X.serve(mut call)?` line, and `X.Live` in `provide`.
- `unsupported closure: a closure or function can be stored or returned only as ..` at a call such as `cx.with_state { mut s => .. }`: a bug of Blood 0.0.25 when the closure call stands directly in a layer method whose result type is exactly `str`. Move the body into a free function with `needs { golem.Api }` and call that, or return a struct.
- `external package 'regex' collides with item 'golem.param.regex'`: this SDK cannot be used together with Blood's `regex` package.
- `wasm-ld: error: ... undefined symbol: secp256k1_context_create` (or another C name): the Blood package wraps a C library. It links natively, not in WebAssembly. Load `golem-add-blood-package`.

## Actors that Golem does not take

Run `blood test`. The test `Golem takes this component` in `src/main_tests.blood` calls `golem.problems()`, which finds what Golem would refuse, for example `the actors: the name Counter is taken already`. The template test only asserts; to see the messages, print them before the assert: `for p in problems { dbg(p.clone()) }`.

- `Multiple agent types with the same name: X (DUPLICATE_AGENT_TYPE_NAME)` at deployment: two services called `X`, also in different components. Rename one; the name in Golem is the service name.
- `Agent type X is not found in the selected deployment`, and `golem actor-type list` lacks `X`: the component compiles, but `App.serve` does not call `X.serve`. Neither `blood check` nor `golem.problems()` notices this.
- `[BindingReferences/UnknownAgentReference] Manifest declares an agent that is not exported by any component`: `agents:` in `golem.yaml` names an actor the code does not have, often after a rename. An actor missing from `agents:` is fine.
- `HTTP_API_MISSING_AGENT_TYPE`: the same for `httpApi`. An actor that is left out of `httpApi` deploys, but its routes answer 404.
- `this package has no golem.LogProcessor, but it is built as 'log-processor'`: the component uses `templates: blood-log-processor`; actors need `templates: blood`, and a processor the other way round.

## Tests

- `This called the host, which only a component has`: a test reached Golem, often through `golem.Machine` (logging, files, environment). Provide `std.Log.Null`, `std.sys.MemFs` and `std.sys.Env.Test` around the actor's layer instead. Load `golem-integration-test-setup` for tests on a server.
- `is a symbolic link, and a load reads only a package's own regular files` naming `golem-temp/repl/...`: `golem repl` left Node packages inside the Blood package. Delete `golem-temp/repl`, or add `src: "src"` to `package.blood` so Blood reads only `src`.

## Stale builds

`golem build` skips a component when `src`, `package.blood` and `package.lock` are unchanged (`[UP-TO-DATE]`). Use `golem build --yes --force-build`, or `golem clean` to remove `golem-temp/`.

## Where a manifest value comes from

```shell
golem component manifest-trace my-shop:main
golem -P verbose component manifest-trace my-shop:main
```

It prints the applied layers and, for `env`, `files`, `plugins`, `config` and `build`, which layer set or merged each value. An existing actor keeps the env vars it was created with; only new actors see changed ones.

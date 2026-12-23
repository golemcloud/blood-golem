---
name: golem-build
description: "Builds the components of a Golem application written in Blood with golem build. Use when asked to build, compile or rebuild a Blood Golem project to WebAssembly, to check that it compiles, or when a build is skipped or seems stale."
---

# Building a Blood application

```shell
golem build --yes
```

Run it next to `golem.yaml`. It builds every component; `golem build --yes my-shop:main` builds one. `golem deploy` builds as well, so a separate build is only needed to check that the code compiles into a component.

For a quick check of the code alone, `blood check` and `blood test` are faster and need no Golem. Use them while writing code, and `golem build` before deploying.

## What a build runs

Each component uses the component template `blood` from `golem.yaml`. Its build step is

```text
blood run <application>/.golem-blood.blood -- build . golem-temp/blood/<component>.wasm
```

run in the component's `dir`. `golem-blood build` finds the SDK that `package.lock` names and runs its build script, which:

1. compiles the package with `blood build --target wasm32-unknown-unknown` (needs `clang` and `wasm-ld`),
2. merges and optimizes it with Binaryen and turns it into a component with `wasm-tools`.

The first build downloads Binaryen and wasm-tools once into `~/.cache/golem-blood` (or `$XDG_CACHE_HOME/golem-blood`), with `curl`, and checks their checksums. `WASM_OPT` and `WASM_TOOLS` point to other copies; `wasm-merge` must lie next to `WASM_OPT`.

The output is `golem-temp/blood/<component name in snake case>.wasm`, for example `golem-temp/blood/my_shop_main.wasm` for `my-shop:main`.

A package with a `golem.LogProcessor` uses the template `blood-log-processor` instead. The two kinds cannot be mixed; the build refuses a package of the other kind.

## Up-to-date checks

The template lists `src`, `package.blood` and `package.lock` as sources. When none changed, `golem build` prints `[UP-TO-DATE]` and skips the step. Files elsewhere, such as a fetched SDK under `.blood/`, do not count. Force a build with

```shell
golem build --yes --force-build
```

`golem clean` removes `golem-temp/`.

## Gotchas

- Do not call `blood build` yourself to make the component; it gives a core module, not a component Golem takes.
- A build that fails inside `sh | ...` lines is a Blood or tool error, not a Golem one. Load `golem-troubleshoot-build`.
- `blood run .golem-blood.blood -- doctor` lists missing tools.
- Golem writes generated TypeScript or Rust clients during `golem build` only when `golem.yaml` has a `bridge` section (see `golem-call-from-external-blood`).

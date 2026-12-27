# Troubleshooting

This page lists the errors you meet when you build, test and deploy a Blood application, each with the message you see and the fix. Every message here comes from a real run with Blood 0.0.19 and Golem 1.6.5.

Find the failing step first. Lines that start with `blood |` come from `golem-blood build`, which runs Blood, `clang`, `wasm-ld` and the WebAssembly tools. Messages with `Failed to stage` or `Failed to deploy` come from the Golem server. `blood check` shows compiler errors alone, faster and without Golem.

## Missing tools stop the build

`blood run .golem-blood.blood -- doctor` prints `ok`, `missing` or `wrong` for `golem`, `blood` and `curl`, and for `clang` and `wasm-ld` together, by compiling a small program. It exits with 1 when something is missing or wrong. Run it first when a build fails before it compiles anything.

| Message | Fix |
|---|---|
| `error: expected type` below `getelementptr nuw` | Clang is older than 19. [Install](./install.md#the-tools) a newer one, and set `BLOOD_CC` to its path. |
| `dyld: Library not loaded: .../libLLVM...dylib` on macOS | The `lld` of Homebrew needs its `llvm`: `brew install llvm`. |
| `could not start wasm-ld` with `hint: wasm-ld was not found` | Install LLD, or set `BLOOD_WASM_LD` to its path. |
| `Program 'blood' not found on PATH` | Put Blood on the `PATH` of the shell that runs `golem`. |
| `blood: ./package.blood: ...` before anything else | `blood run .golem-blood.blood` reads the `package.blood` of its folder first. Repair that file. |
| `golem-blood: could not download https://github.com/WebAssembly/binaryen/...` | The first build downloads Binaryen and wasm-tools with `curl`. Fix the network, or set `WASM_OPT` and `WASM_TOOLS` to installed copies. |

## Every actor needs three lines in main.blood

`src/main.blood` connects the actors to Golem. An actor `Shelf` appears in `needs` of `App`, in a `Shelf.serve(mut call)?` line, and with its layer `Shelf.Live` in the last `provide`:

<!-- snippet: docs/snippets/cli/src/main.blood#main -->
```blood
/// The entry point of the component. For another actor, add it to `needs` and `serve` of
/// `App`, and its layer to the last `provide`.
namespace docs_cli.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_cli.Shelf } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_cli.Shelf.serve(mut call)?
    }
}

/// Golem enters the component here.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_cli.Shelf.Live, App } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

A missing layer fails at compile time:

```text
missing_provider: layer `broken_desk.main.App` needs `broken_desk.extra.Pantry`
```

Add `Pantry.Live` to the last `provide`.

A missing `serve` line shows only at the deployment: the component compiles, and `golem.problems()` finds nothing. Golem learns about an actor from `serve`, so `golem deploy` stops with `Manifest declares an agent that is not exported by any component` when `golem.yaml` names the actor. If `golem.yaml` does not name it, the deployment succeeds, and a call fails with `Agent type Pantry is not found in the selected deployment`. Add the `serve` line.

## A closure in a method that returns str does not compile

Blood 0.0.25 has a bug: a closure call such as `cx.with_state { mut s => .. }` that stands directly in a layer method whose return type is exactly `str` is refused:

```text
[access] unsupported closure: a closure or function can be stored or returned only as a `fn(T) -> R`, ...
```

The method in question looks like this (not compiled, because it fails):

```text
fn summary() -> str {
    cx.with_state { mut s => "${s.total}" }
}
```

There are two workarounds. Move the body into a free function with `needs { golem.Api }` and call that function from the method, or return a struct that holds the string. The bug needs a return type of exactly `str`.

## Golem refuses some actors that compile

The template's test `Golem takes this component` in `src/main_tests.blood` calls `golem.problems()`, which reports what Golem would refuse. It only asserts that the list is empty; to read the messages, print them first with `for p in problems { dbg(p.clone()) }`. See [Testing](./testing.md).

- Two services with the same name: the test says ``the actors: the name `Counter` is taken already``, and a deployment says `Multiple agent types with the same name: Counter (DUPLICATE_AGENT_TYPE_NAME)`. This also happens when the two services are in different components, because the actor type name is the service name without its namespace. Rename one.
- `this package has no golem.LogProcessor, but it is built as 'log-processor'`: the component in `golem.yaml` uses `templates: blood-log-processor`, but its code has actors. Actors need `templates: blood`; a log processor needs `templates: blood-log-processor`.

## golem.yaml names actors that the code lacks

`agents:` and `httpApi` in `golem.yaml` refer to actor types by name. After a rename, the old name stays there:

```text
[BindingReferences/UnknownAgentReference] Manifest declares an agent that is not exported by any component
```

For `httpApi` the deployment fails with `HTTP_API_MISSING_AGENT_TYPE`. Correct the name. The opposite case gives no error: an actor that is missing from `agents:` works, and an actor that is missing from `httpApi` deploys, but its routes answer 404.

An unknown field in `golem.yaml` stops every command with ``unknown field `colour`, expected one of ...``, which lists the allowed fields.

## Settings from golem.yaml

- `{{PANTRY_DISTRICT}}` in an `env` value with no such variable in the shell: the build stops with `undefined value` and `missing: PANTRY_DISTRICT`. Export the variable before `golem deploy`.
- `Found duplicated IFS targets`, or `Found conflicting archive mapping for source`: two `files` entries write the same `targetPath`. Keep one.
- An actor keeps the environment variables it was created with. Only new actors see a changed value.
- ``the git working tree has uncommitted changes and `allowDirty` is false``: the deployment version comes from Git. Commit first, or set `allowDirty: true`.

`golem component manifest-trace APP:COMPONENT` shows which layer of `golem.yaml` set each value of `env`, `files`, `plugins`, `config` and `build`.

## Tests that reach the host

`blood test` runs without Golem. A test that reaches a host function, often through `golem.Machine` for logging, files or the environment, fails with `This called the host, which only a component has.` Provide the test layers instead: `std.Log.Null`, `std.sys.MemFs` and `std.sys.Env.Test`. If one is missing, the compiler names it, for example `missing_provider: layer Shelf.Live needs std.sys.Env`.

## Blood packages that do not work in a component

- `external package 'regex' collides with item 'golem.param.regex'`: Blood's `regex` package cannot be used with this SDK.
- `wasm-ld: error: ... undefined symbol: secp256k1_context_create`, or another C name: the package wraps a C library. It links natively, not to WebAssembly.

## golem repl breaks blood check

`golem repl` writes Node packages to `golem-temp/repl`, inside the Blood package. Afterwards `blood check` fails with `is a symbolic link, and a load reads only a package's own regular files`. Add `src: "src"` to `package.blood`, so that Blood reads only `src`, or delete `golem-temp/repl`.

## Commands that refuse

| Message | Cause |
|---|---|
| `Worker already exists` | `golem actor new` for an actor ID that exists. Calls create actors on their own; `actor new` is only needed for an actor without calls. |
| `Plugin desk-watcher/1 is not available in this environment` | The plugin is registered but not granted to the environment. |
| `golem-blood: a name has small letters, digits and _, but not: Bad-Name` | `blood run .golem-blood.blood -- component` takes names like `billing`. |
| `../other-desk already has a golem.yaml` | `golem-blood new` makes only new applications; use `blood run .golem-blood.blood -- component` inside an existing one. |

## Stale builds

`golem build` skips a component when `src`, `package.blood` and `package.lock` are unchanged and prints `[UP-TO-DATE]`. `golem build --yes --force-build` builds it anyway, and `golem clean` removes `golem-temp/`.

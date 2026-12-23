# How it works

`golem build` turns a Blood package into a WebAssembly component that Golem runs. This page follows that path, so that you know what is in a component, why a build needs Clang, and what the parts cost.

## A build has four steps

`golem build` runs `blood run .golem-blood.blood -- build`, which runs the script `build-component.sh` of the SDK version in `package.lock`:

1. `blood build --target wasm32-unknown-unknown --emit cdylib` compiles the package, the SDK and its C runtime into one core WebAssembly module.
2. `wasm-merge` adds a small stand-in module for the imports that only the other kind of component has. A component with actors never imports the interface of log processors, and a log processor never imports the one of actors.
3. `wasm-opt --asyncify -O2` rewrites the module so that a waiting invocation can step aside. The [section on waiting](#a-waiting-call-unwinds-the-blood-stack) explains why.
4. `wasm-tools component embed` adds the WIT world of the SDK, and `wasm-tools component new` wraps the module into a component.

The script downloads Binaryen 134 (for `wasm-merge` and `wasm-opt`) and wasm-tools 1.248.0 once, checks their SHA-256 sums, and keeps them in `~/.cache/golem-blood`. Set `WASM_OPT` or `WASM_TOOLS` to use your own; `wasm-merge` must be in the same folder as `wasm-opt`. `blood run .golem-blood.blood -- doctor` lists the tools that you install yourself: Golem, Blood, Clang, `wasm-ld` and `curl`.

::: tip
`BLOOD_FLAGS=--symbols golem build` keeps the names of functions in the component, so that a trap shows a readable stack trace.
:::

## The derive writes the glue

`@derive(golem.Actor)` on a service writes, at compile time:

- `serve`, which takes the calls that are meant for this actor type and leaves the others alone;
- the description of the actor type that Golem reads when you deploy: its constructor, methods, types, limits, HTTP routes and documentation;
- loading and saving of snapshots, when the actor asks for them;
- the client, such as `Counter.Client`, that other actors use to call it.

The derive refuses at compile time most of what Golem would refuse at deployment, such as a method that waits without `fails { golem.Cancelled }`. `golem.problems()` finds the rest, such as two actors with the same name, and it runs in a unit test without a server.

## Generated bindings connect Blood and the host

The SDK talks to Golem through the WebAssembly component model. Its bindings are generated from the WIT files of Golem 1.6 by `wit-bindgen` 0.59.0, in two parts:

- Blood code below `golem.*` (for example `golem.agent.host` or `golem.wasi.keyvalue`), with a Blood type for each WIT type and a function for each import and export;
- C code that the component model's calling convention needs: one small shim for each import and export, and the runtime `rt.c`, which keeps the state of each running invocation.

This C code is why a build needs Clang and `wasm-ld`. Your code rarely touches the bindings: the SDK wraps them in Blood types such as `golem.Cx`, `golem.Pending` or `golem.Stream`.

Golem enters the component through the function that your `main.blood` exports as `blood_dispatch`. It provides the layers once, and hands each call to `golem.entry.dispatch`, which finds the method and calls `App.serve`:

<!-- snippet: examples/counter/src/main.blood -->
```blood
/// The entry point of the component. Only `App` and the list of layers change
/// from one project to the next.
namespace counter.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, counter.Counter } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        counter.Counter.serve(mut call)?
    }
}

/// Golem enters the component here. Each `provide` may only use what the ones
/// around it provide, so the SDK's runtime comes first and the actors last.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, counter.Counter.Live, App } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

## A waiting call unwinds the Blood stack

A method that calls another actor, sleeps, reads a stream or waits for a person has to give control back to Golem while it waits. The component model does this with asynchronous exports: the export returns to the host with a set of things it waits for, and the host calls back when one of them is ready.

Blood has no way to leave a function in the middle and come back to it later. The build [works around this](./temporary-parts.md#asyncify-stands-in-for-async-and-await) with Binaryen's Asyncify pass, which rewrites the functions on the way to a wait. At a wait, `rt.c` unwinds the Blood stack into a buffer and returns to the host. When the host calls back, it rewinds the stack and the Blood code goes on after the wait, as if nothing had happened.

What follows from this:

- Each waiting invocation runs as a task with its own shadow stack of 256 KiB and an Asyncify buffer of 64 KiB, so 320 KiB of memory while it runs. A task that uses more than its stack ends the instance with the trap `blood_task_stack_overflow`, before it could answer with a broken heap.
- Golem 1.6 runs the invocations of one actor strictly one after another. While a method waits, every other call to the same actor stays in Golem's queue. Only the cached answer of a `@golem.read_only` method comes back at once.
- What waiting gives you today is several waits at the same time inside one invocation: calls that you `start` and then wait for in any order, `golem.Io.any` over several things, and streams next to other work. It also gives cancellation a place to happen.
- A task that finds what it waits for ready 64 times in a row yields once, so that a source that is always ready cannot starve the others.
- A method that takes `mut state` never waits. It runs from start to end without a pause, and can change the state directly. A method that takes `golem.Cx` can wait, and reaches the state only inside `cx.with_state`. In Golem 1.6 nothing else touches the state during a pause, but Golem 2.0 is going to overlap the invocations of an actor, and code written this way stays correct then.
- A call cannot outlive the invocation that started it. Do not keep a running call in the state of an actor; streams are fine.

::: warning Golem does not cancel waiting calls yet
Golem 1.6.5 has not enabled the asynchronous cancel built-ins of the component model, and it never cancels a running invocation. `golem.Cancelled` is in the types so that code that waits is ready for it.
:::

## What it costs

Measured with `examples/counter` (one actor) and `examples/features` (32 actors, 3 Golem functions, 3 middleware and 3 routers), on Linux x86-64, Blood 0.0.19:

| Step | counter, bytes | features, bytes |
| --- | ---: | ---: |
| Core module from `blood build` | 1,336,484 | 3,752,410 |
| After `wasm-merge` | 1,255,292 | 3,521,060 |
| After `wasm-opt -O2`, without Asyncify | 1,214,103 | 3,516,338 |
| After `wasm-opt --asyncify -O2` | 1,279,290 | 3,789,131 |
| The component | 1,345,212 | 3,945,017 |
| The component, compressed with `gzip -9` | 459,414 | 1,267,300 |

Asyncify adds 5 % to the counter and 8 % to the larger component. The rest of the size is the SDK, the generated bindings and Blood's standard library, not your code: the counter has about 110 lines of code.

A build of the counter takes 3 seconds and one of `features` 7 seconds on an 8-core desktop (Ryzen 7 3800X), with Blood's cache warm. The first build of a package also compiles its dependencies, and the first build on a machine downloads Binaryen and wasm-tools.

At run time, Asyncify makes the functions that it rewrites a little slower, because they check after their calls whether the stack is unwinding or rewinding. This page has no measurement of that cost.

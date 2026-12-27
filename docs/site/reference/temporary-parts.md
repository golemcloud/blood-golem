# What is temporary

Blood is an early pre-alpha version, and Golem's own tools do not know it yet. So the SDK gets around a few gaps in ways that we do not want to keep. This page says what each workaround does, what it costs you, and what is going to replace it. Most of them never show in the code you write, and the last two sections are about the ones that do.

| Workaround | Why it exists | What replaces it |
| --- | --- | --- |
| The program `.golem-blood.blood` | `golem` cannot create or build Blood applications | Blood as a language of the Golem CLI |
| Binaryen's Asyncify pass | Blood cannot suspend a function in WebAssembly | Suspending functions in Blood, or in WebAssembly itself |
| C code in the bindings | Blood does not know the component model | Bindings without C |
| Stand-ins for unused exports | A Blood library cannot leave out an export | Exports that a library can choose |
| The function `dispatch` in each application | A Blood library cannot export for its users | Exports from the library |

## The program golem-blood stands in for the Golem CLI

For the official languages, `golem new` writes an application from a template, `golem build` knows how to compile it, and the CLI installs skills for coding agents. For Blood, `golem-blood` does all three. It is a file of your application, so that everybody who checks it out can build it, and `golem.yaml` tells `golem build` to call it:

```yaml
componentTemplates:
  blood:
    build:
      - command: blood run "{{ appRootDir }}/.golem-blood.blood" -- build . "{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"
```

The program holds little itself. It asks Blood for the SDK version in `package.lock`, and runs the build of that version. The build downloads Binaryen and `wasm-tools` once, because there is no other way to get the same versions on every machine.

**What it costs:** you download a program instead of using the CLI that you have, and you update it with `blood run .golem-blood.blood -- update`. The program is Blood source, so a new release of Blood can refuse to compile it. `golem build` then stops with an error in `.golem-blood.blood`, and `update` cannot help, because it is a part of the same file. Download the file again, as [Install](../start/install.md#your-first-application) shows, or go back to the Blood release that [Compatibility](./compatibility.md) names.

**What comes next:** Blood is meant to become a language of the official Golem CLI. Then the program, the `componentTemplates` section and the downloads go away. Your packages, actors and tests stay as they are.

## Asyncify stands in for async and await

An actor waits a lot: for other actors, for HTTP answers, for timers and for people. While it waits, control has to go back to Golem. Rust and TypeScript have `async` and `await` for this: their compilers cut a function into the parts between its waits. Blood has no such thing. Its tasks run on a pool of threads, or one at a time in tests, and [neither works in WebAssembly](https://github.com/anomalyco/blood/issues/1018) yet.

So the build changes the finished program instead. Binaryen's Asyncify pass rewrites every function that can be on the way to a wait. When a call has to wait, those functions store their local variables in a buffer and return, one after another, until Golem has control. When the answer is there, they are called again, load their variables, and jump back to the place of the wait. Your code sees an ordinary call that took a while. [How it works](./how-it-works.md#a-waiting-call-unwinds-the-blood-stack) has the details.

**What it costs:**

- The component gets larger: by 5 % for a small one, by 8 % for one with 32 actors.
- Each waiting invocation needs 320 KiB for its stack and the buffer. A program that needs more than 256 KiB of stack in one invocation stops with `blood_task_stack_overflow`.
- Rewritten functions run a little slower. We have not measured by how much.
- A stack trace shows the rewritten program.

**What comes next:** either of two things makes the pass unnecessary. Blood could learn to compile functions that suspend. Or WebAssembly engines could switch stacks themselves, which the stack switching proposal of WebAssembly is about. Neither has a date. The SDK hides the mechanism behind `golem.Cx` and `golem.Io`, so we can exchange it without changes to your actors.

## C code stands in for component support in Blood

Golem runs WebAssembly components, and Blood produces core modules. The generated bindings close the gap with Blood code, C shims and a small C runtime, and `wasm-tools` wraps the result into a component. The generator is a part of [Golem's fork of wit-bindgen](https://github.com/golemcloud/wit-bindgen), and not of the official project.

**What it costs:** you need Clang and `wasm-ld`, although your own code has no C in it. `package.blood` has to allow C code from the SDK with `allow_ffi: true`.

**What comes next:** with support for the component model in Blood, the shims could become Blood code. Blood's repository has an [open issue about WASI Preview 2](https://github.com/anomalyco/blood/issues/2743), which would be a first step.

## Stand-ins fill exports that a component does not have

The SDK holds the code for actors and Golem functions and the code for log processors, and Blood links the exports of both into every program. Golem would take the wrong ones for real. So the build merges a small module into the program that takes the place of the other kind. This is also why one component cannot hold actors and a log processor, and why a log processor has a build template of its own, `blood-log-processor`.

## Every application has the same entry point

This function is the same in every application, apart from the list of layers:

<!-- snippet: examples/counter/src/main.blood#home-entry -->
```blood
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

Golem has to find an exported function in your program, and in Blood only the application itself can export one. The list of layers is yours and stays. We would like the rest to move into the SDK.

## A bug of the compiler limits methods that return str

Blood 0.0.19 to 0.0.25 refuse a closure, such as the one of `cx.with_state`, directly in a method that returns `str`. The message is "a closure or function can be stored or returned only as ..". Move the body into a function, or return a struct. The bug is [known](https://github.com/anomalyco/blood/issues/395), and a fix has been proposed. [Troubleshooting](../start/troubleshooting.md) shows the workaround.

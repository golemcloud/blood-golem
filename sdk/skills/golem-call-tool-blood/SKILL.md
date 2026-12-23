---
name: golem-call-tool-blood
description: Calls a Golem function (tool) from a Blood actor (agent), with the typed client that `@derive(golem.Function)` writes, or by name for built-in functions such as `bash` and for functions imported from MCP. Use when a Blood actor should run a function or command, send it stdin, read its stdout and stderr, start several calls, fire and forget, or handle its declared and protocol errors. Not for defining the function (golem-define-tool-blood).
---

# Calling a Golem function from a Blood actor

An actor can only call the Golem functions that the `tools:` key of its component lists in `golem.yaml`, apart from Golem's built-in `bash`, which every deployment binds without an entry (an entry `bash:` of your own replaces that binding and then needs `filesystemAccess: allowed`). Calls go through the middleware listed there, from top to bottom:

```yaml
components:
  app:main:
    tools:
      words: {}
```

## What a model gets wrong

- The client is a linear handle. Open it with `Words.Client.new()?` and close it with `defer Words.Client.close(move function)` on the next line. `Words.Client.named("other")?` uses a function that the application has under another name.
- Every call waits, so the method takes `mut cx: golem.Cx<S>`, passes `mut cx.io`, and lists `golem.Cancelled` and `golem.RemoteError` after `fails`. `RemoteError` is the transport and the refusals: `Refused` for `golem.InvalidInput`, `AgainstRules` for a broken rule or `golem.ConstraintViolation`, `NotFound` for a function that is not there.
- The arguments are the command's parameters in order. A parameter with a default takes an `Option`: `.None` means the default. A required standard input comes first, as bytes.
- A declared failure of the command comes back as itself: `function.count(..)` fails with `golem.InputFailed`, so the method lists it too. With `run_with`, failures are the `.Err` of `found.result` instead; with two or more they are a `golem.OneOf2<A, B>` (and so on), in the order of their names.
- A running function waits while nobody reads its output. Read `next_stdout` (and `next_stderr`) to the end before `wait`, or use `run_with`, which does all of it.
- A `golem.FunctionRun` cannot outlive the call of the method that started it: do not keep one in the actor's state.

## Only the result

<!-- snippet: docs/snippets/functions/src/editor.blood#call-simple -->
```blood
fn longest(mut cx: golem.Cx<u32>, words: Vec<str>) -> str fails { golem.Cancelled, golem.RemoteError } {
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    function.longest(mut cx.io, words)?
}
```

## With a standard input

<!-- snippet: docs/snippets/functions/src/editor.blood#call-stdin -->
```blood
fn count(mut cx: golem.Cx<u32>, text: str) -> Counts
    fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }
{
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    // The standard input is required, so it comes first.
    let counts = function.count(mut cx.io, std.bytes.of_str(text))?
    cx.with_state { mut n => n = n + 1 }
    counts
}
```

## The result and what the command prints

`m_call(..)` prepares a call. Exactly one of `run`, `run_with(mut io, bytes)`, `start`, `start_open` or `trigger` makes it.

<!-- snippet: docs/snippets/functions/src/editor.blood#call-printed -->
```blood
fn top(mut cx: golem.Cx<u32>, text: str, limit: u32) -> Summary fails { golem.Cancelled, golem.RemoteError } {
    let function = Words.Client.new()?
    defer Words.Client.close(move function)

    // `.Some(limit)` sets the option; `.None` would take its default.
    let found = function.top_call(.Some(limit), false, true).run_with(mut cx.io, std.bytes.of_str(text))?
    let words = match found.result {
        .Ok(shown) => shown.len().to_u32(),
        // A declared failure of the command, here `NoWords`.
        .Err(_) => 0,
    }
    Summary { words, printed: printed(found.stdout) }
}
```

`found` also has `stderr`, and `cut_short`, which says why an output is not complete.

## Streaming in both directions

<!-- snippet: docs/snippets/functions/src/editor.blood#call-streams -->
```blood
fn top_of_pieces(mut cx: golem.Cx<u32>, pieces: Vec<str>) -> str
    fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }
{
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    let run = function.top_call(.Some(3), false, false).start_open()?
    defer golem.FunctionRun.close(move run)

    for piece in pieces { if !run.write(mut cx.io, std.bytes.of_str(piece))? { break } }
    // Without this the function learns that its input is not complete.
    run.end_stdin(mut cx.io)?

    // Read the output to its end before `wait`: a function waits while nobody reads.
    let out: Vec<u8> = []
    while run.next_stdout(mut cx.io)? is .Some(bytes) { for b in bytes { out.push(b) } }
    let _ = run.wait(mut cx.io)?
    printed(out)
}
```

`run.write` returns `false` when the function stopped reading. `run.cancel()` asks Golem to stop the call; `wait` then fails with `RemoteError.Protocol`. Several calls can run at once: start them all, then `wait` for each.

## Fire and forget

<!-- snippet: docs/snippets/functions/src/editor.blood#call-trigger -->
```blood
fn later(state: u32, words: Vec<str>) fails { golem.RemoteError } {
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    function.longest_call(words).trigger()?
}
```

## Built-in and MCP functions

Blood cannot generate a typed client for a function that no Blood code defines. Find it by name with `golem.function_type`, and call a command with JSON:

<!-- snippet: docs/snippets/functions/src/editor.blood#call-builtin -->
```blood
fn shell(mut cx: golem.Cx<u32>, script: str) -> str fails { golem.Cancelled, FunctionTrouble } {
    // A built-in or MCP tool has no typed client. Find it by its name.
    let .Some(bash) = golem.function_type("bash") else { fail FunctionTrouble { why: "this actor may not use bash" } }
    let .Some(run) = bash.command("run") else { fail FunctionTrouble { why: "bash has no command run" } }
    let remote = bash.open() catch { e => fail FunctionTrouble { why: std.text.show(e) } }
    defer golem.FunctionRemote.close(move remote)

    // The arguments are a JSON object, as `run.json_schema()` describes them.
    let params = golem.to_json(BashArgs { script: script.clone() }) catch {
        golem.BadValue { reason } => fail FunctionTrouble { why: reason.clone() }
    }
    let result = run.fetch(remote, mut cx.io, params) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        // The arguments do not fit the command.
        golem.BadValue { reason } => fail FunctionTrouble { why: reason.clone() },
        // A failure that the command declares, with its exit code.
        golem.CommandFailed { name, exit_code, payload } =>
            fail FunctionTrouble { why: "${name} (${exit_code}): ${payload.encode()}" },
        e => fail FunctionTrouble { why: std.text.show(e) },
    }
    result.encode()
}
```

`bash run` returns `{"stdout": .., "stderr": .., "exit_code": .., "cwd": ..}`; check `exit_code` yourself, since a script that fails is no failure of the function. A bash script can call the application's Golem functions by name, such as `words longest fig banana`. `golem.function_types()` lists every function that the actor may use, and `command.json_schema()` says what a command takes. `run.run(remote, mut io, params, .Some(bytes))` also sends a standard input and returns the output.

## Try it

```shell
golem actor invoke 'Editor("e1")' top '"the cat and the dog\nThe end"' 2
golem actor invoke 'Editor("e1")' shell '"echo hello; words longest fig banana"'
```

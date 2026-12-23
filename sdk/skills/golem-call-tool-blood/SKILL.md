---
name: golem-call-tool-blood
description: Calls a Golem tool from a Blood agent, with the typed client that `@derive(golem.Tool)` writes, or by name for built-in tools such as `bash` and for MCP tools. Use when a Blood agent should run a tool or command, send it stdin, read its stdout and stderr, start several calls, fire and forget, or handle its declared and protocol errors. Not for defining the tool (golem-define-tool-blood).
---

# Calling a tool from a Blood agent

An agent can only call the tools that the `tools:` of its component lists in `golem.yaml`, apart from Golem's built-in `bash`, which every deployment binds without an entry (an entry `bash:` of your own replaces that binding and then needs `filesystemAccess: allowed`). Calls go through the middleware listed there, from top to bottom:

```yaml
components:
  app:main:
    tools:
      words: {}
```

## What a model gets wrong

- The client is a linear handle. Open it with `Words.Client.new()?` and close it with `defer Words.Client.close(move tool)` on the next line. `Words.Client.named("other")?` uses a tool that the application has under another name.
- Every call waits, so the method takes `mut cx: golem.Cx<S>`, passes `mut cx.io`, and lists `golem.Cancelled` and `golem.RemoteError` after `fails`. `RemoteError` is the transport and the refusals: `Refused` for `golem.InvalidInput`, `AgainstRules` for a broken rule or `golem.ConstraintViolation`, `NotFound` for a tool that is not there.
- The arguments are the command's parameters in order. A parameter with a default takes an `Option`: `.None` means the default. A required standard input comes first, as bytes.
- A declared failure of the command comes back as itself: `tool.count(..)` fails with `golem.InputFailed`, so the method lists it too. With `run_with`, failures are the `.Err` of `found.result` instead; with two or more they are a `golem.OneOf2<A, B>` (and so on), in the order of their names.
- A running tool waits while nobody reads its output. Read `next_stdout` (and `next_stderr`) to the end before `wait`, or use `run_with`, which does all of it.
- A `golem.ToolRun` cannot outlive the call of the method that started it: do not keep one in the agent's state.

## Only the result

<!-- snippet: docs/snippets/tools/src/editor.blood#call-simple -->
```blood
fn longest(mut cx: golem.Cx<u32>, words: Vec<str>) -> str fails { golem.Cancelled, golem.RemoteError } {
    let tool = Words.Client.new()?
    defer Words.Client.close(move tool)
    tool.longest(mut cx.io, words)?
}
```

## With a standard input

<!-- snippet: docs/snippets/tools/src/editor.blood#call-stdin -->
```blood
fn count(mut cx: golem.Cx<u32>, text: str) -> Counts
    fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }
{
    let tool = Words.Client.new()?
    defer Words.Client.close(move tool)
    // The standard input is required, so it comes first.
    let counts = tool.count(mut cx.io, std.bytes.of_str(text))?
    cx.with_state { mut n => n = n + 1 }
    counts
}
```

## The result and what the command prints

`m_call(..)` prepares a call. Exactly one of `run`, `run_with(mut io, bytes)`, `start`, `start_open` or `trigger` makes it.

<!-- snippet: docs/snippets/tools/src/editor.blood#call-printed -->
```blood
fn top(mut cx: golem.Cx<u32>, text: str, limit: u32) -> Summary fails { golem.Cancelled, golem.RemoteError } {
    let tool = Words.Client.new()?
    defer Words.Client.close(move tool)

    // `.Some(limit)` sets the option; `.None` would take its default.
    let found = tool.top_call(.Some(limit), false, true).run_with(mut cx.io, std.bytes.of_str(text))?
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

<!-- snippet: docs/snippets/tools/src/editor.blood#call-streams -->
```blood
fn top_of_pieces(mut cx: golem.Cx<u32>, pieces: Vec<str>) -> str
    fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }
{
    let tool = Words.Client.new()?
    defer Words.Client.close(move tool)
    let run = tool.top_call(.Some(3), false, false).start_open()?
    defer golem.ToolRun.close(move run)

    for piece in pieces { if !run.write(mut cx.io, std.bytes.of_str(piece))? { break } }
    // Without this the tool learns that its input is not complete.
    run.end_stdin(mut cx.io)?

    // Read the output to its end before `wait`: a tool waits while nobody reads.
    let out: Vec<u8> = []
    while run.next_stdout(mut cx.io)? is .Some(bytes) { for b in bytes { out.push(b) } }
    let _ = run.wait(mut cx.io)?
    printed(out)
}
```

`run.write` returns `false` when the tool stopped reading. `run.cancel()` asks Golem to stop the call; `wait` then fails with `RemoteError.Protocol`. Several calls can run at once: start them all, then `wait` for each.

## Fire and forget

<!-- snippet: docs/snippets/tools/src/editor.blood#call-trigger -->
```blood
fn later(state: u32, words: Vec<str>) fails { golem.RemoteError } {
    let tool = Words.Client.new()?
    defer Words.Client.close(move tool)
    tool.longest_call(words).trigger()?
}
```

## Built-in and MCP tools

Blood cannot generate a typed client for a tool that no Blood code defines. Find it by name with `golem.tool_type`, and call a command with JSON:

<!-- snippet: docs/snippets/tools/src/editor.blood#call-builtin -->
```blood
fn shell(mut cx: golem.Cx<u32>, script: str) -> str fails { golem.Cancelled, ToolTrouble } {
    // A built-in or MCP tool has no typed client. Find it by its name.
    let .Some(bash) = golem.tool_type("bash") else { fail ToolTrouble { why: "this agent may not use bash" } }
    let .Some(run) = bash.command("run") else { fail ToolTrouble { why: "bash has no command run" } }
    let remote = bash.open() catch { e => fail ToolTrouble { why: std.text.show(e) } }
    defer golem.ToolRemote.close(move remote)

    // The arguments are a JSON object, as `run.json_schema()` describes them.
    let params = golem.to_json(BashArgs { script: script.clone() }) catch {
        golem.BadValue { reason } => fail ToolTrouble { why: reason.clone() }
    }
    let result = run.fetch(remote, mut cx.io, params) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        // The arguments do not fit the command.
        golem.BadValue { reason } => fail ToolTrouble { why: reason.clone() },
        // A failure that the command declares, with its exit code.
        golem.CommandFailed { name, exit_code, payload } =>
            fail ToolTrouble { why: "${name} (${exit_code}): ${payload.encode()}" },
        e => fail ToolTrouble { why: std.text.show(e) },
    }
    result.encode()
}
```

`bash run` returns `{"stdout": .., "stderr": .., "exit_code": .., "cwd": ..}`; check `exit_code` yourself, since a script that fails is no failure of the tool. A bash script can call the application's tools by name, such as `words longest fig banana`. `golem.tool_types()` lists every tool that the agent may use, and `command.json_schema()` says what a command takes. `run.run(remote, mut io, params, .Some(bytes))` also sends a standard input and returns the output.

## Try it

```shell
golem agent invoke 'Editor("e1")' top '"the cat and the dog\nThe end"' 2
golem agent invoke 'Editor("e1")' shell '"echo hello; words longest fig banana"'
```

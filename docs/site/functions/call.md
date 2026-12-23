# Calling functions

An actor calls a Golem function through the client that `@derive(golem.Function)` writes: a typed Blood function for each command, which waits for the result, and a way to send a standard input and read the output while the function runs. Golem functions that no Blood code defines, such as the built-in `bash`, are called by their names, with JSON.

## The smallest call

<!-- snippet: docs/snippets/functions/src/editor.blood#call-simple -->
```blood
fn longest(mut cx: golem.Cx<u32>, words: Vec<str>) -> str fails { golem.Cancelled, golem.RemoteError } {
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    function.longest(mut cx.io, words)?
}
```

The component may only call the functions that its `tools:` in `golem.yaml` lists, apart from the built-in `bash`, which every deployment binds without an entry. Calls go through the middleware listed there:

```yaml
components:
  app:main:
    tools:
      words: {}
```

## The actor

<!-- snippet: docs/snippets/functions/src/editor.blood#editor -->
```blood
/// Looks at texts with the function `words`. The state counts the texts.
@derive(golem.Actor)
pub service Editor {
    fn new(name: str) -> u32

    /// Only the result.
    fn longest(mut cx: golem.Cx<u32>, words: Vec<str>) -> str fails { golem.Cancelled, golem.RemoteError }

    /// A command with a standard input. Its declared failures come through, too.
    fn count(mut cx: golem.Cx<u32>, text: str) -> Counts
        fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }

    /// The result and what the command prints.
    fn top(mut cx: golem.Cx<u32>, text: str, limit: u32) -> Summary fails { golem.Cancelled, golem.RemoteError }

    /// Sends the text piece by piece, and reads the output meanwhile.
    fn top_of_pieces(mut cx: golem.Cx<u32>, pieces: Vec<str>) -> str
        fails { golem.Cancelled, golem.RemoteError, golem.InputFailed }

    /// Starts a call and does not wait for it.
    fn later(state: u32, words: Vec<str>) fails { golem.RemoteError }

    /// Runs a script with Golem's built-in function `bash`, and returns its result.
    fn shell(mut cx: golem.Cx<u32>, script: str) -> str fails { golem.Cancelled, FunctionTrouble }
}
```

## The client is a handle

`Words.Client.new()?` opens the client, and `Words.Client.close(move function)` gives it up; `defer` on the next line does that at the end. `Words.Client.named("other")?` opens it for a function that the application has under another name. A call of the client waits, so the method takes `mut cx: golem.Cx<S>` and passes `mut cx.io`.

A `golem.FunctionRun`, a running call, cannot outlive the invocation that started it. Do not keep one in the actor's state.

## Arguments come in order

The arguments are the command's parameters in the order of its definition. For a parameter with a default the client takes an `Option`: `.None` means the default. A standard input that the command requires comes first, as bytes:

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

## Two kinds of errors

A call fails with `golem.RemoteError` when it did not get to the command or the command refused it: `Refused` for `golem.InvalidInput`, `AgainstRules` for a broken rule or a `golem.ConstraintViolation`, and `NotFound` for a function that is not there. A failure that the command declares comes back as itself, so `count` above fails with `golem.InputFailed`, and the method lists it.

```shell
$ golem actor invoke 'Editor("e1")' longest '["two words"]'
{ error: { tag: "Refused", value: "`two words` is more than one word" } }
```

## The result and what the function prints

`top_call(..)` prepares a call without making it. Exactly one of `run`, `run_with(mut io, bytes)`, `start`, `start_open` and `trigger` makes it. `run_with` sends the input, reads both outputs and waits for the result, all at the same time:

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

```shell
$ golem actor invoke 'Editor("e1")' top '"the cat and the dog\nThe end"' 2
{ ok: { words: 2, printed: "2 the\n1 cat\n" } }
```

Here a declared failure is the `.Err` of `found.result`. With two or more failures it is a `golem.OneOf2<A, B>` (and so on), in the order of their names. `found.stderr` has the standard error, and `found.cut_short` says why an output is not complete.

## Streaming in both directions

`start_open` starts the call with an open standard input:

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

A function waits while nobody reads its output, so read `next_stdout` and `next_stderr` to their ends before `wait`. `run.write` returns `false` when the function has stopped reading. `run.cancel()` asks Golem to stop the call, and `wait` then fails with `RemoteError.Protocol`. Several calls can run at the same time: `start` each of them, then `wait` for each.

## Fire and forget

<!-- snippet: docs/snippets/functions/src/editor.blood#call-trigger -->
```blood
fn later(state: u32, words: Vec<str>) fails { golem.RemoteError } {
    let function = Words.Client.new()?
    defer Words.Client.close(move function)
    function.longest_call(words).trigger()?
}
```

`trigger` makes the call without waiting for its result. What the function prints and returns is lost.

## Built-in and MCP functions have no typed client

`golem.function_type(name)` finds a Golem function that the actor may use, built in or imported from an MCP server, with its commands and what they take. A command is called with a JSON object:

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

```shell
$ golem actor invoke 'Editor("e3")' shell '"echo hello; words longest fig banana"'
{ ok: "{\"stdout\":\"hello\\nbanana\",\"stderr\":\"\",\"exit_code\":0,\"cwd\":\"/\"}" }
```

`bash` needs no entry in `golem.yaml`: Golem binds it to every deployment, with `filesystemAccess: allowed`. An entry `tools: {bash: ..}` of your own replaces that binding, so it then needs `filesystemAccess: allowed` as well.

A script that fails is no failure of `bash`: check `exit_code`. The script can call the application's own Golem functions by name, as `words` above. `golem.function_types()` lists every function the actor may use, `command.json_schema()` describes a command's arguments, and `command.run(remote, mut io, params, .Some(bytes))` also sends a standard input and returns the output.

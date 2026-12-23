---
name: golem-define-tool-blood
description: Defines a Golem function (tool), a stateless command that people, models and actors call like a command-line program, in Blood with `@derive(golem.Function)`. Use when the user asks to create a Golem function, a command, a CLI-like program, subcommands, flags, options, positionals, stdin/stdout streams or exit codes in a Blood Golem application. Not for calling a function (golem-call-tool-blood) or wrapping one (golem-tools-middleware-blood).
---

# Defining a Golem function in Blood

A Golem function is a Blood `service` with `@golem.Function(version: "..")` and `@derive(golem.Function)`. Each operation is a command; an operation called `run` is what the function does without a command. Every call gets a fresh instance, so a function has no state: no `new`, and operations take no state parameter. Run `blood guide` before writing Blood; do not guess its syntax.

## What a model gets wrong

- The function's name in Golem is the service name in small letters with `-` between words (`Words` is `words`, `WordCount` is `word-count`), unless `@golem.Function(name: "..")`. Commands are operation names with `-` for `_`; `@golem.command(path: "index add")` nests them.
- The type of a parameter decides what it becomes: `bool` a flag, `Option<T>` an option, `Vec<T>` a repeated option, `Map<K, V>` `--name key=value`, anything else a positional, or an option when `@golem.arg.default` gives it a default. Use `@golem.arg.tail(x: true)` for "all remaining positionals".
- Defaults are written in JSON; a text needs no quotes: `@golem.arg.default(limit: 10, mark: "Never")`.
- A command that reads stdin or writes stdout takes `mut io: golem.Io` first and lists `golem.Cancelled` after `fails`. Streams are the parameters `mut stdin: golem.Input`, `mut stdout: golem.Output`, `mut stderr: golem.Output`. Reading can fail with `golem.InputFailed`.
- `stdout.write_text(mut io, ..)?` returns `false` when the caller stopped reading: stop then.
- Refuse bad arguments with `fail golem.InvalidInput { reason }` (callers get `RemoteError.Refused`) or `fail golem.ConstraintViolation { reason }` (`RemoteError.AgainstRules`). Never `assert`. Other declared failures are part of the description, with exit code 1, or 2 when listed in `@golem.usage_errors`; `@golem.exit_codes(NoWords: 3)` sets one.
- `@golem.Function(groups: "filter (f): Text for --help.")` describes a group of commands, with aliases in parentheses, one group per line. `@golem.Function(needs_files: true)` lets the function read the files of the calling actor, and deployment fails until its binding in `golem.yaml` says `lines: {filesystemAccess: allowed}`.
- Rarer arguments: `@golem.arg.only_delimited(words: true)` takes a `Vec` only as `--words a,b` (with `delimiter`; `--words a --words b` is refused). `@golem.arg.verbatim(words: true)` on a tail keeps values that start with `-`. `@golem.arg.last_wins(rename: true)` lets a `Map` key repeat, the last value counting; otherwise Golem refuses `duplicate key for --rename`. `@golem.arg.accepts_stdio(words: true)` only describes that the values may come from stdin: the command must take `mut stdin: golem.Input` and read it itself.
- The function goes into the component like an actor: `Words.serve(mut call)?` in `App.serve`, `Words` in the `needs` of `App`, and `Words.Live` in the `provide` of `dispatch`. It also goes into `golem.yaml`.

## The Golem function

<!-- snippet: docs/snippets/functions/src/words.blood#tool -->
```blood
/// A function: something that people, models and actors call like a program on a
/// command line. Every call gets a fresh instance, so a function has no state.
///
/// ```
/// cat notes.txt | words count
/// cat notes.txt | words top -n 3 --ignore-case
/// words longest apple banana fig
/// ```
namespace docs_functions;

/// What `count` finds.
@derive(golem.Schema, Eq, Show)
pub struct Counts { pub lines: u32, pub words: u32, pub bytes: u64 }

/// A word and how often it comes.
@derive(golem.Schema, Eq, Show)
pub struct Frequency { pub word: str, pub times: u32 }

/// There is no word in the input.
@derive(golem.Schema, Eq, Show)
pub struct NoWords {}

/// Counts the words in a text.
@golem.Function(version: "1.0.0")
@derive(golem.Function)
pub service Words {
    /// Counts the lines, words and bytes of the standard input.
    @golem.command(read_only: true, idempotent: true, destructive: false, open_world: false)
    @golem.arg.mime(stdin: "text/plain")
    @golem.arg.required(stdin: true)
    fn count(mut io: golem.Io, mut stdin: golem.Input) -> Counts fails { golem.Cancelled, golem.InputFailed }

    /// Prints the words that come most often, one on each line.
    @golem.arg.doc(limit: "How many words to print.", all: "Prints every word.", ignore_case: "Counts `The` as `the`.")
    @golem.arg.short(limit: "n", ignore_case: "i")
    @golem.arg.default(limit: 10)
    @golem.arg.mime(stdin: "text/plain", stdout: "text/plain")
    @golem.arg.required(stdin: true)
    @golem.rules(exclusive: "limit, all")
    @golem.exit_codes(NoWords: 3)
    @golem.command(examples: "The three most common words: words top -n 3")
    fn top(
        mut io: golem.Io,
        limit: u32,
        all: bool,
        ignore_case: bool,
        mut stdin: golem.Input,
        mut stdout: golem.Output,
    ) -> Vec<Frequency> fails { golem.Cancelled, golem.InputFailed, NoWords }

    /// Returns the longest of the words. The first one wins a tie.
    @golem.arg.tail(words: true)
    @golem.arg.least(words: 1)
    fn longest(words: Vec<str>) -> str fails { golem.InvalidInput }
}
```

`@golem.rules(exclusive: "limit, all")` lets Golem refuse `top -n 1 --all` before the command runs, also before any middleware. A rule names parameters by their Blood names; a parameter counts when it is given and not at its default. The other kinds are `must: "a | b"`, `together: "a & b"`, `implies: "a -> b"` and `forbids: "a -> b"`, with `;` between several of a kind.

Other attributes, each `@golem.arg.<name>(param: value)`: `doc`, `short`, `aliases`, `default`, `option`, `positional`, `tail`, `least`, `most`, `separator`, `count` (`-vvv`), `global` (shared by a group of commands), `env`, `value_name`, `bare`, `negatable`, `delimiter`, `mime` and `required` (for streams). `@golem.param.*` limits values as for actors. `@golem.command(read_only: true, idempotent: true, destructive: false, open_world: false)` gives hints to models, and `examples: "Title: words top -n 3"` adds an example.

## The implementation

<!-- snippet: docs/snippets/functions/src/words.blood#tool-live -->
```blood
layer Words.Live: Words needs { golem.Api } {
    fn count(mut io: golem.Io, mut stdin: golem.Input) -> Counts fails { golem.Cancelled, golem.InputFailed } {
        let text = stdin.read_text(mut io)?
        Counts { lines: lines_of(text), words: words_of(text).len().to_u32(), bytes: text.len() }
    }

    fn top(
        mut io: golem.Io,
        limit: u32,
        all: bool,
        ignore_case: bool,
        mut stdin: golem.Input,
        mut stdout: golem.Output,
    ) -> Vec<Frequency> fails { golem.Cancelled, golem.InputFailed, NoWords } {
        let found = frequencies(words_of(stdin.read_text(mut io)?), ignore_case)
        if found.is_empty() { fail NoWords {} }

        let shown: Vec<Frequency> = []
        for f in found {
            if !all && shown.len() == limit.to_u64() { break }
            shown.push(f.clone())
            // `false` means that the caller stopped reading.
            if !stdout.write_text(mut io, "${f.times} ${f.word}\n")? { break }
        }
        shown
    }

    fn longest(words: Vec<str>) -> str fails { golem.InvalidInput } {
        let best = ""
        for w in words {
            if w.contains(" ") { fail golem.InvalidInput { reason: "`${w}` is more than one word" } }
            if w.len() > best.len() { best = w.clone() }
        }
        best
    }
}
```

## golem.yaml

The application lists the functions that its components implement at the top level:

```yaml
tools:
  words: {}
```

A component's actors may only call the functions that its own `tools:` lists (see golem-call-tool-blood).

## Check and try it

A unit test finds mistakes in the description that Golem would refuse at deployment:

<!-- snippet: docs/snippets/functions/src/tools_tests.blood#describe-tests -->
```blood
test "Golem takes the function and the middleware" {
    assert docs_functions.Words.describe().problems() == []
    assert docs_functions.Budget.describe().problems() == []
    assert docs_functions.Journal.describe().problems() == []
    assert docs_functions.KiloShipping.describe().problems() == []
}
```

Then `golem deploy --yes`, and call it from the command line. `--component` names the component that owns the call; `--stdin FILE` sends a file, `--stdout` prints what the command writes:

```shell
golem function invoke --component app:main words -- --help
golem function invoke --component app:main --stdin notes.txt --stdout words -- top -n 2 -i
golem function invoke --component app:main words -- longest fig apple kiwi
```

The CLI prints the result as JSON after the output, and exits with 1 on every failure. Inside Golem's built-in `bash` function, where actors and models run scripts, a failure has its own exit code: `printf '' | words top; echo $?` prints `3`. A broken rule says only `tool command constraint 0 is not satisfied` (exit code 2), and too few tail values `tail words has invalid cardinality`.

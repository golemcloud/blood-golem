# Defining tools

A tool is a function that people, language models and agents call like a program on a command line: with commands, options, flags, a standard input and output, and an exit code. In Blood you write it as a `service` with `@derive(golem.Tool)`, and Golem checks its arguments before your code runs.

## A tool that counts words

<!-- snippet: docs/snippets/tools/src/words.blood#tool -->
```blood
/// A tool: something that people, models and agents call like a program on a
/// command line. Every call gets a fresh instance, so a tool has no state.
///
/// ```
/// cat notes.txt | words count
/// cat notes.txt | words top -n 3 --ignore-case
/// words longest apple banana fig
/// ```
namespace docs_tools;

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
@golem.Tool(version: "1.0.0")
@derive(golem.Tool)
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

<!-- snippet: docs/snippets/tools/src/words.blood#tool-live -->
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

The tool goes into the component like an agent, and `golem.yaml` lists it at the top level:

<!-- snippet: docs/snippets/tools/src/main.blood#main -->
```blood
/// The entry point of the component. Tools and middleware go into `App` like agents.
namespace docs_tools.main;

/// Everything this component offers. Each part takes the calls that are meant for it.
layer App: golem.Component needs {
    golem.Api,
    docs_tools.Words,
    docs_tools.Editor,
    docs_tools.Budget,
    docs_tools.Journal,
    docs_tools.Shipping,
    docs_tools.KiloShipping,
    docs_tools.Library,
    docs_tools.Ledger,
    docs_tools.Sessions,
} {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_tools.Words.serve(mut call)?
        docs_tools.Editor.serve(mut call)?
        docs_tools.Budget.serve(mut call)?
        docs_tools.Journal.serve(mut call)?
        docs_tools.Shipping.serve(mut call)?
        docs_tools.KiloShipping.serve(mut call)?
        docs_tools.Library.serve(mut call)?
        docs_tools.Ledger.serve(mut call)?
        docs_tools.Sessions.serve(mut call)?
    }
}
```

```yaml
tools:
  words: {}
```

After `golem deploy --yes` it runs from the command line:

```shell
$ golem tool invoke --component app:main words -- --help
Usage: words [COMMAND]

Counts the words in a text.

Commands:
  count            Counts the lines, words and bytes of the standard input.
  top              Prints the words that come most often, one on each line.
  longest          Returns the longest of the words. The first one wins a tie.

Options:
  -h, --help      Print help (reserved only when undeclared)

$ printf 'the cat and the dog\nThe end\n' > notes.txt
$ golem tool invoke --component app:main --stdin notes.txt --stdout words -- top -n 2 -i
3 the
1 cat
```

`--component` names the component that owns the call. `--stdin` sends a file, and `--stdout` prints what the command writes. The CLI prints the result as JSON after the output.

## Every call starts fresh

A tool has no state. It has no `new`, and its operations take no state parameter. Each operation is a command, named like the operation with `-` for `_`; an operation called `run` is what the tool does without a command. `@golem.command(path: "index add")` puts a command into a group. The name of the tool is the service name in small letters, unless `@golem.Tool(name: "..")` gives another.

## The type of a parameter decides its form

| Type | On the command line |
| --- | --- |
| `bool` | a flag, `--all` |
| `Option<T>` | an option, `--name value` |
| `Vec<T>` | an option that can come more than once |
| `Map<K, V>` | `--name key=value` |
| anything else | a positional, or an option when it has a default |

The attributes in `golem.arg` change this, one parameter at a time: `doc`, `short`, `aliases`, `default`, `option`, `positional`, `tail` (all remaining positionals), `least` and `most` (how many values a tail has), `separator`, `count` (`-vvv`), `global` (an option of a whole group of commands), `env`, `value_name`, `bare`, `negatable` and `delimiter`. Defaults are JSON, but a text needs no quotes. The attributes in `golem.param` limit values, as they do for agents.

## Streams are parameters

`mut stdin: golem.Input`, `mut stdout: golem.Output` and `mut stderr: golem.Output` are the standard streams. A command with streams waits for them, so it takes `mut io: golem.Io` first and lists `golem.Cancelled` among its failures. `@golem.arg.required(stdin: true)` makes the input necessary, and `@golem.arg.mime` names its media types.

`stdin.read_text(mut io)?` reads everything, and fails with `golem.InputFailed` when the caller could not send all of it. `stdin.next(mut io)?` reads piece by piece. `stdout.write_text(mut io, ..)?` returns `false` when the caller has stopped reading; stop writing then.

## Golem checks the rules first

`@golem.rules(exclusive: "limit, all")` lets Golem refuse `words top -n 1 --all` before the command runs, and before any middleware. A parameter counts when it is given and is not at its default. The other kinds of rules are `must: "a | b"`, `together: "a & b"`, `implies: "a -> b"` and `forbids: "a -> b"`, with `;` between several rules of a kind.

::: warning
Golem's message for a broken rule is only `tool command constraint 0 is not satisfied`, and for a tail with too few values `tail words has invalid cardinality`.
:::

## Failures have exit codes

A command refuses bad arguments with `fail golem.InvalidInput { reason }` or `fail golem.ConstraintViolation { reason }`, as Golem itself does; never with `assert`, which breaks the call. Other failures that it declares, such as `NoWords`, are part of its description. Their exit code is 1, or 2 when `@golem.usage_errors(NoWords: true)` calls them a mistake of the caller; `@golem.exit_codes(NoWords: 3)` chooses one.

The exit code counts inside Golem's built-in `bash` tool, where agents and models run scripts: `printf '' | words top; echo $?` prints `3` there. The `golem tool invoke` command exits with 1 on every failure.

## Hints for models

`@golem.command(read_only: true, idempotent: true, destructive: false, open_world: false)` tells a model what a command does to the world. When one of them is given, the others are what models assume otherwise: a command that destroys things and reaches the outside world. `examples: "The three most common words: words top -n 3"` adds an example, and `@golem.formatters(..)` names ways to show a result.

## A unit test finds mistakes

`describe()` returns what Golem will get to know about the tool, and `problems()` what Golem would refuse at deployment:

<!-- snippet: docs/snippets/tools/src/tools_tests.blood#describe-tests -->
```blood
test "Golem takes the tool and the middleware" {
    assert docs_tools.Words.describe().problems() == []
    assert docs_tools.Budget.describe().problems() == []
    assert docs_tools.Journal.describe().problems() == []
    assert docs_tools.KiloShipping.describe().problems() == []
}
```

`blood test` runs it without Golem. Next: [call the tool from an agent](call.md), or [put middleware around it](middleware.md).

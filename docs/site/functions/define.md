# Defining functions

A Golem function is a stateless program that people, language models and actors call like a program on a command line: with commands, options, flags, a standard input and output, and an exit code. Every call gets a fresh sandbox. In Blood you write it as a `service` with `@derive(golem.Function)`, and Golem checks its arguments before your code runs.

## A Golem function that counts words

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

The function goes into the component like an actor, and `golem.yaml` lists it under `tools` at the top level:

<!-- snippet: docs/snippets/functions/src/main.blood#main -->
```blood
/// The entry point of the component. Functions and middleware go into `App` like actors.
namespace docs_functions.main;

/// Everything this component offers. Each part takes the calls that are meant for it.
layer App: golem.Component needs {
    golem.Api,
    docs_functions.Words,
    docs_functions.Lines,
    docs_functions.Editor,
    docs_functions.Budget,
    docs_functions.Journal,
    docs_functions.Shipping,
    docs_functions.KiloShipping,
} {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_functions.Words.serve(mut call)?
        docs_functions.Lines.serve(mut call)?
        docs_functions.Editor.serve(mut call)?
        docs_functions.Budget.serve(mut call)?
        docs_functions.Journal.serve(mut call)?
        docs_functions.Shipping.serve(mut call)?
        docs_functions.KiloShipping.serve(mut call)?
    }
}

/// Golem enters the component here.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide {
            golem.Machine,
            docs_functions.Words.Live,
            docs_functions.Lines.Live,
            docs_functions.Editor.Live,
            docs_functions.Budget.Live,
            docs_functions.Journal.Live,
            docs_functions.Shipping.Live,
            docs_functions.KiloShipping.Live,
            App,
        } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

```yaml
tools:
  words: {}
```

After `golem deploy --yes` it runs from the command line:

```shell
$ golem function invoke --component app:main words -- --help
Usage: words [COMMAND]

Counts the words in a text.

Commands:
  count            Counts the lines, words and bytes of the standard input.
  top              Prints the words that come most often, one on each line.
  longest          Returns the longest of the words. The first one wins a tie.

Options:
  -h, --help      Print help (reserved only when undeclared)

$ printf 'the cat and the dog\nThe end\n' > notes.txt
$ golem function invoke --component app:main --stdin notes.txt --stdout words -- top -n 2 -i
3 the
1 cat
```

`--component` names the component that owns the call. `--stdin` sends a file, and `--stdout` prints what the command writes. The CLI prints the result as JSON after the output.

## Every call starts fresh

A Golem function has no state. It has no `new`, and its operations take no state parameter. Each operation is a command, named like the operation with `-` for `_`; an operation called `run` is what the function does without a command. `@golem.command(path: "index add")` puts a command into a group. The name of the function is the service name in small letters, with `-` between words: `Words` is `words`, and `WordCount` is `word-count`. `@golem.Function(name: "..")` gives another.

## The type of a parameter decides its form

| Type | On the command line |
| --- | --- |
| `bool` | a flag, `--all` |
| `Option<T>` | an option, `--name value` |
| `Vec<T>` | an option that can come more than once |
| `Map<K, V>` | `--name key=value` |
| anything else | a positional, or an option when it has a default |

The attributes in `golem.arg` change this, one parameter at a time: `doc`, `short`, `aliases`, `default`, `option`, `positional`, `tail` (all remaining positionals), `least` and `most` (how many values a tail has), `separator`, `count` (`-vvv`), `global` (an option of a whole group of commands), `env`, `value_name`, `bare`, `negatable` and `delimiter`. Defaults are JSON, but a text needs no quotes. The attributes in `golem.param` limit values, as they do for actors.

## Streams are parameters

`mut stdin: golem.Input`, `mut stdout: golem.Output` and `mut stderr: golem.Output` are the standard streams. A command with streams waits for them, so it takes `mut io: golem.Io` first and lists `golem.Cancelled` among its failures. `@golem.arg.required(stdin: true)` makes the input necessary, and `@golem.arg.mime` names its media types.

`stdin.read_text(mut io)?` reads everything, and fails with `golem.InputFailed` when the caller could not send all of it. `stdin.next(mut io)?` reads piece by piece. `stdout.write_text(mut io, ..)?` returns `false` when the caller has stopped reading; stop writing then.

## Groups, files and rarer arguments

A second Golem function of the example uses the rest of the attributes:

<!-- snippet: docs/snippets/functions/src/lines.blood#lines -->
```blood
/// Picks lines of a text.
@golem.Function(version: "1.0.0", needs_files: true, groups: "filter (f): Keeps, drops or changes lines of the standard input.")
@derive(golem.Function)
pub service Lines {
    /// Prints the lines that contain one of the words.
    @golem.command(path: "filter keep")
    @golem.arg.doc(words: "The words, with commas between them.")
    @golem.arg.delimiter(words: ",")
    @golem.arg.only_delimited(words: true)
    @golem.arg.required(stdin: true)
    fn keep(mut io: golem.Io, words: Vec<str>, mut stdin: golem.Input, mut stdout: golem.Output) -> u32
        fails { golem.Cancelled, golem.InputFailed }

    /// Prints the lines that contain none of the words. The words come after `--`, and
    /// may start with `-`.
    @golem.command(path: "filter drop")
    @golem.arg.tail(words: true)
    @golem.arg.separator(words: "--")
    @golem.arg.verbatim(words: true)
    @golem.arg.required(stdin: true)
    fn drop_lines(mut io: golem.Io, words: Vec<str>, mut stdin: golem.Input, mut stdout: golem.Output) -> u32
        fails { golem.Cancelled, golem.InputFailed }

    /// Replaces words, as in `--rename cat=dog`. When a word comes twice, the last one counts.
    @golem.command(path: "filter rename")
    @golem.arg.last_wins(rename: true)
    @golem.arg.required(stdin: true)
    fn rename(mut io: golem.Io, rename: Map<str, str>, mut stdin: golem.Input, mut stdout: golem.Output) -> u32
        fails { golem.Cancelled, golem.InputFailed }

    /// Counts the lines of a file of the calling actor.
    fn count(path: str) -> u32 fails { golem.InvalidInput }

    /// Joins the words with spaces. Without words, it reads them from the standard input.
    @golem.arg.tail(words: true)
    @golem.arg.accepts_stdio(words: true)
    fn join(mut io: golem.Io, words: Vec<str>, mut stdin: golem.Input) -> str
        fails { golem.Cancelled, golem.InputFailed }
}
```

- `@golem.Function(groups: "filter (f): ..")` describes the group of commands `filter`, with the alias `f` and a text for `--help`. Several groups go on lines of their own.
- `@golem.Function(needs_files: true)` says that the function reads files: `count` reads the files of the calling actor, so `lines count /n.txt` in the `bash` of an actor counts the lines of that actor's `/n.txt`. Golem refuses the deployment until the binding allows it: `tool requires filesystem access but no files are provisioned; set filesystemAccess: allowed`. The binding goes under the component, or under an actor:

```yaml
components:
  app:main:
    tools:
      lines: {filesystemAccess: allowed}
```

- `only_delimited(words: true)` takes the values of a `Vec` only in one option with delimiters: `--words cat,dog` works, and `--words cat --words dog` fails with `--words cannot be repeated`.
- `verbatim(words: true)` keeps values that start with `-` as they are: `lines filter drop -- -x` drops the lines with `-x`.
- `last_wins(rename: true)` lets a key of a `Map` come twice, and the last value counts: `--rename cat=dog --rename cat=cow` renames `cat` to `cow`. Without it, Golem refuses a repeated key with `duplicate key for --rename`.
- `accepts_stdio(words: true)` tells callers that the values of a tail or a positional may come from the standard input instead. Golem only puts it into the description: the command needs a `stdin` parameter and reads it itself, as `join` does when it gets no words. Without a `stdin` parameter, Golem refuses a call with an input: `stdin declaration does not match the supplied attachment`.

## Golem checks the rules first

`@golem.rules(exclusive: "limit, all")` lets Golem refuse `words top -n 1 --all` before the command runs, and before any middleware. A parameter counts when it is given and is not at its default. The other kinds of rules are `must: "a | b"`, `together: "a & b"`, `implies: "a -> b"` and `forbids: "a -> b"`, with `;` between several rules of a kind.

::: warning
Golem's message for a broken rule is only `tool command constraint 0 is not satisfied`, and for a tail with too few values `tail words has invalid cardinality`.
:::

## Failures have exit codes

A command refuses bad arguments with `fail golem.InvalidInput { reason }` or `fail golem.ConstraintViolation { reason }`, as Golem itself does; never with `assert`, which breaks the call. Other failures that it declares, such as `NoWords`, are part of its description. Their exit code is 1, or 2 when `@golem.usage_errors(NoWords: true)` calls them a mistake of the caller; `@golem.exit_codes(NoWords: 3)` chooses one.

The exit code counts inside Golem's built-in `bash` function, where actors and models run scripts: `printf '' | words top; echo $?` prints `3` there. The `golem function invoke` command exits with 1 on every failure.

## Hints for models

`@golem.command(read_only: true, idempotent: true, destructive: false, open_world: false)` tells a model what a command does to the world. When one of them is given, the others are what models assume otherwise: a command that destroys things and reaches the outside world. `examples: "The three most common words: words top -n 3"` adds an example, and `@golem.formatters(..)` names ways to show a result.

## A unit test finds mistakes

`describe()` returns what Golem will get to know about the function, and `problems()` what Golem would refuse at deployment:

<!-- snippet: docs/snippets/functions/src/tools_tests.blood#describe-tests -->
```blood
test "Golem takes the function and the middleware" {
    assert docs_functions.Words.describe().problems() == []
    assert docs_functions.Budget.describe().problems() == []
    assert docs_functions.Journal.describe().problems() == []
    assert docs_functions.KiloShipping.describe().problems() == []
}
```

`blood test` runs it without Golem. Next: [call the function from an actor](call.md), or [put middleware around it](middleware.md).

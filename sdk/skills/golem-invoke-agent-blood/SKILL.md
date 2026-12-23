---
name: golem-invoke-agent-blood
description: "Invokes methods of deployed Blood actors (agents) with golem actor invoke, and writes their arguments in the syntax the CLI expects. Use when asked to call, invoke, run, test or try a method of a Blood actor from the command line, to pass records, enums, options or lists as arguments, or to trigger or schedule a call."
---

# Invoking a Blood actor with `golem actor invoke`

```shell
golem actor invoke 'Shelf("pantry")' take '"tea"' 1
```

The command is `golem actor invoke`; Golem 1.6 also accepts the older spelling `golem agent invoke`. It waits for the result, creates the actor on its first call, and streams the actor's log while it runs. The actor ID is the actor type (the service name) with the arguments of `new` in parentheses; quote it in single quotes. The method name is the Blood name, such as `restock`. The CLI also takes close matches and says so: `Fuzzy matched pattern restoc as restock`.

## Argument syntax

Golem has no Blood syntax. For Blood components it uses TypeScript literals and says so: `Invocation result in fallback TypeScript syntax`. Pass one shell argument per parameter, in order, without the state parameter (`state`, `cx`).

For these types:

<!-- snippet: docs/snippets/cli/src/shelf.blood#types -->
```blood
/// How an item has to be kept.
@derive(golem.Schema, std.Json, Eq, Show)
pub enum Keep {
    Dry,
    Cold,
    /// In a freezer, below this many degrees Celsius.
    Frozen { below: i32 },
}

/// One kind of item on the shelf.
@derive(golem.Schema, std.Json, Eq, Show)
pub struct Item {
    pub name: str,
    pub count: u32,
    pub keep: Keep,
    pub note: Option<str>,
}
```

the arguments are:

| Blood | CLI argument |
|---|---|
| `str` | `'"tea"'`, in double quotes; plain `tea` also works for a `str` parameter |
| `u32`, `u64`, `i32` | `1`, `-18` |
| `Vec<str>` | `'["tea", "rice"]'` |
| enum case | `'{ tag: "Dry" }'` |
| enum case with fields | `'{ tag: "Frozen", value: { below: -18 } }'` |
| `Option<str>` | `'"garden"'`, or `undefined` / `null` for `.None` |
| struct | `'{ name: "tea", count: 3, keep: { tag: "Dry" }, note: undefined }'` |

Gotchas, each seen with Golem 1.6.5:

- Every field of a struct must be present. Leaving out an `Option` field fails with `could not parse value`; write `note: undefined`.
- Strings take double quotes only; `'tea'` inside a struct fails.
- An enum case is `{ tag: "Dry" }`, never the bare `"Dry"` and never `dry`.
- The structural form that `golem actor invoke --help` offers, such as `("tea",3,Dry,n)`, does not parse for Blood components.

## Results

- A plain result prints as a literal: `2`, `"north"`, `[]`, `undefined` for `.None`.
- A method with `fails { E }` prints `{ ok: 2 }`, or `{ error: { name: "tea", left: 0 } }` when it failed. The CLI exits with 0 in both cases.
- `--format json` prints one document with `result` (the text) and `resultJson` (typed value and schema). Load `golem-cli-structured-output`.

## Options

- `-n`, `--no-stream`: no log lines, only the result.
- `-t`, `--trigger`: send the call and return at once.
- `-i KEY`, `--idempotency-key KEY`: a call with a key that ran already is not run again. Needed to cancel a queued call (`golem-cancel-queued-invocation`).
- `--trigger --schedule-at 2027-03-15T10:30:00Z`: run it later; the time is RFC 3339 in UTC.
- `-E NAME`: an environment of `golem.yaml` other than the first. With Golem 1.6.5 the prefix form `staging/Shelf("pantry")` still called the actor in `local` when `staging` had a server of its own, so use `-E`.

## Errors

- `The requested method name (x) was not found`: the CLI lists the methods the actor has.
- `Failed to parse agent name ... Expected '"'`: the arguments of `new` need quotes: `Shelf("pantry")`, not `Shelf(pantry)`.
- `Agent type X is not found in the selected deployment`: not deployed, or not served by `App` in `src/main.blood`.

`golem actor-type get Shelf` shows the constructor in the same syntax.

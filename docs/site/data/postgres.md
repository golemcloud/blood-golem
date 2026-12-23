# PostgreSQL

`golem.sql.PostgresDb(address)` connects an actor to PostgreSQL through Golem. It is a `sql.Db` for Blood's `sql` package, with transactions, savepoints and migrations, and `golem.sql.Postgres` adds exact values, answers in parts and the words of the database. [Databases](databases.md) explains what the three databases have in common.

## A library in Postgres

After `blood run .golem-blood.blood -- add sql`:

<!-- snippet: docs/snippets/functions/library/src/library.blood#library -->
```blood
/// What can go wrong in the library.
@derive(golem.Schema, Eq, Show)
pub enum LibraryError {
    /// There is a book with this title already.
    Taken,
    Unknown,
    /// All copies are out.
    Out,
    Trouble { why: str },
}

@derive(golem.Actor)
pub service Library {
    fn new(name: str) -> u64

    /// Creates the tables, and returns how many changes were new.
    fn open(state: u64) -> u64 fails { LibraryError }

    fn add(state: u64, book: Book) fails { LibraryError }
    fn find(state: u64, title: str) -> Option<Book> fails { LibraryError }

    /// Lends a copy in one transaction, and returns how many are left.
    fn lend(state: u64, title: str, reader: str) -> i64 fails { LibraryError }

    /// The same, with a pause in the middle of the transaction. When a crash undoes
    /// the transaction, it begins again.
    fn lend_slowly(mut cx: golem.Cx<u64>, title: str, reader: str, pause_ms: u64) -> i64
        fails { golem.Cancelled, LibraryError }

    /// Lends each book that has a copy left, all in one transaction.
    fn lend_all(state: u64, titles: Vec<str>, reader: str) -> Vec<bool> fails { LibraryError }

    /// The titles, read in parts.
    fn titles(state: u64) -> Vec<str> fails { LibraryError }

    /// Sets and reads a price as an exact decimal number, such as `"12.50"`.
    fn set_price(state: u64, title: str, price: str) fails { LibraryError }
    fn price(state: u64, title: str) -> Option<str> fails { LibraryError }

    /// How many loans began on the days from `from` to `to`, both included. An empty
    /// `to` has no end.
    fn loans_between(state: u64, from: str, to: str) -> i64 fails { LibraryError }

    /// The days with loans, read from a range of Postgres.
    fn loan_days(state: u64) -> str fails { LibraryError }
}
```

<!-- snippet: docs/snippets/functions/library/src/library.blood#plain -->
```blood
fn open(state: u64) -> u64 fails { LibraryError } { sql.migrate(CHANGES) catch { e => fail trouble(e) } }

fn add(state: u64, book: Book) fails { LibraryError } {
    let _ = Book.insert(book) catch { e => fail trouble(e) }
}

fn find(state: u64, title: str) -> Option<Book> fails { LibraryError } {
    sql"select id, title, copies from docs_books where title = ${title}".query_opt<Book>() catch {
        e => fail trouble(e)
    }
}
```

The layer goes into `dispatch`, in one `provide` with the actor:

<!-- snippet: docs/snippets/functions/library/src/main.blood#main -->
```blood
/// The entry point of the component.
namespace docs_library.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_library.Library } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } { docs_library.Library.serve(mut call)? }
}

/// The address of the database, from a variable that `golem.yaml` sets for the actor.
fn address() -> str needs { std.sys.Env } {
    match std.sys.Env.var("LIBRARY_DATABASE") { .Some(url) => url, .None => "" }
}

/// Golem enters the component here. `PostgresDb` is the `sql.Db` of the layers inside it.
/// Its connection opens with the first statement.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine } {
            provide { golem.sql.PostgresDb(address()), docs_library.Library.Live, App } {
                golem.entry.dispatch(export, state, args)
            }
        }
    }
}
```

`golem.yaml` sets the variable for the actor. Plain statements need nothing else. This actor also uses savepoints, so it needs a card: the default lines, because a card replaces the default one, and one line for what Golem cannot read in the database `docs_functions` ([Databases](databases.md#plain-statements-need-no-card) explains it). The actor goes under `agents:` in `golem.yaml`:

<!-- snippet: docs/snippets/functions/golem.yaml#library-agent -->
```yaml
Library:
  env:
    LIBRARY_DATABASE: "{{ LIBRARY_DATABASE }}"
  initialCard:
    lowerBound:
      positive:
        - "filesystem(?agent) @ ?agent : * : /**"
        - "network() @ ?agent : * : *"
        - "env(?agent) @ ?agent : * : *"
        - "oplog(?agent) @ ?agent : * : *"
        - "config(?agent) @ ?agent : * : *"
        - "secret(?env) @ ?agent : * : *"
        - "agent(?env/*/*) @ ?agent : * : *"
        - "environment(?env) @ ?agent : * : *"
        - "component(?component) @ ?agent : * : *"
        - "tool(?env/*/*) @ ?agent : * : *"
        - "kv(?env) @ ?agent : * : *.**"
        - "blob(?env) @ ?agent : * : *.**"
        - "rdbms(?env) @ ?agent : * : *.*.*"
        - "card(?account) @ ?agent : * : *"
        - "rdbms(?env) @ ?agent : unanalyzed : database(docs_functions)"
      negative: []
    upperBound: {positive: [], negative: []}
```

Golem fills `{{ LIBRARY_DATABASE }}` from the shell that deploys: `LIBRARY_DATABASE=postgres://user:secret@127.0.0.1:5432/docs_functions golem deploy`. The actor still gets an ordinary environment variable.

```shell
$ golem actor invoke 'Library("main")' open
{ ok: 2 }
$ golem actor invoke 'Library("main")' add '{ id: 1, title: "Dune", copies: 2 }'
{ ok: undefined }
$ golem actor invoke 'Library("main")' add '{ id: 3, title: "Dune", copies: 1 }'
{ error: { tag: "Taken" } }
```

## How it differs from a direct connection

- Golem begins every transaction with the default isolation level, so `TxMode.Exclusive` fails with `sql.Error.Usage`.
- `exec_script` runs its statements in one transaction, and the script cannot begin or end transactions itself.
- A `str` is bound as `text`. For other types use `PgValue` with `golem.sql.Postgres`, whose places are written as `$1` or `?`.
- Savepoints, `TxMode.ReadOnly`, `create type` and most casts need the `unanalyzed` line of the card.

## Every Postgres type has a value

`PgValue` has a case for each type: `Int2` to `Int8`, `Float4`, `Float8`, `Numeric(str)`, `Money`, `Text`, `Varchar`, `Json`, `Jsonb`, `Bytea`, `Uuid`, `Inet`, `Date`, `Time`, `TimeTz`, `Timestamp`, `TimestampTz { time, offset }`, `Interval`, `Array`, `Range`, `Enum`, `Composite`, `Domain`, and the `pgvector` types.

<!-- snippet: docs/snippets/functions/library/src/library.blood#exact -->
```blood
fn set_price(state: u64, title: str, price: str) fails { LibraryError } {
    let changed = golem.sql.Postgres.execute(
        .Auto,
        "update docs_books set price = $1 where title = $2",
        [.Numeric(price.clone()), .Text(title.clone())],
    ) catch { p => fail problem(p) }
    if changed == 0 { fail LibraryError.Unknown }
}

fn price(state: u64, title: str) -> Option<str> fails { LibraryError } {
    let answer = golem.sql.Postgres.query(.Auto, "select price from docs_books where title = $1", [.Text(title.clone())]) catch {
        p => fail problem(p)
    }
    if answer.rows.is_empty() { fail LibraryError.Unknown }
    match answer.rows[0][0] {
        .Numeric(digits) => .Some(digits.clone()),
        _ => .None,
    }
}
```

```shell
$ golem actor invoke 'Library("main")' set_price '"Emma"' '"0.0000000001"'
$ golem actor invoke 'Library("main")' price '"Emma"'
{ ok: "0.0000000001" }
$ golem actor invoke 'Library("main")' set_price '"Dune"' '"12.50"'
$ golem actor invoke 'Library("main")' price '"Dune"'
{ ok: "12.5" }
```

A `Numeric` keeps every digit, but an answer has no zeros at the end, because Golem does not say how many there were.

::: warning Some values cannot be read
- Golem cannot read an array that contains NULL, nor `jsonpath`: select `x::text` instead. A NULL array comes back as an empty one, so ask for `x is null` where that matters, and an empty array is refused as a parameter: write `'{}'::int4[]` in the SQL.
- Postgres does not take a composite value from Golem that has a NULL in it.
- Golem cannot read `infinity` as a date or time, and nothing here holds `24:00:00`.
:::

## Answers in parts

<!-- snippet: docs/snippets/functions/library/src/library.blood#stream -->
```blood
fn titles(state: u64) -> Vec<str> fails { LibraryError } {
    let rows = golem.sql.Postgres.stream(.Auto, "select title from docs_books order by title", []) catch {
        p => fail problem(p)
    }
    defer golem.sql.PostgresStream.close(move rows)

    let out: Vec<str> = []
    while (rows.next() catch { p => fail problem(p) }) is .Some(part) {
        for row in part.rows { out.push(row[0].text() ?? "") }
    }
    out
}
```

`rows.columns()` describes the columns, and `part.read<golem.sql.PgValue, Book>()?` turns a part into rows of a type with `@derive(sql.Row)`.

## Transactions and crashes

`sql.tx`, `golem.sql.Within` with savepoints and `sql.tx_retry` work as [Databases](databases.md#transactions) shows. A crash in a transaction makes the next statement fail with `sql.Error.Busy`, and `tx_retry` begins again.

A deferred constraint that fails at the commit also gives `sql.Error.Busy`, and `tx_retry` cannot help there. Make remote calls outside the transaction, because `tx_retry` repeats them.

## Error kinds come from English messages

Golem passes on only the message of Postgres, not its code. `sql.Error.UniqueViolation`, `NotFound`, `Constraint` and the other kinds are read from the English words of that message. A server with another `lc_messages` gives `sql.Error.Internal` for a violated constraint, so `add` above would fail with `Trouble` instead of `Taken`. Keep `lc_messages` at `en_US` or `C` for the databases of actors.

## Ranges

A range is `PgValue.Range { kind, from, to }`. `kind` is a `PgRange`: `Int4`, `Int8`, `Num`, `Ts`, `TsTz`, `Date`, or `Custom(name)` for a range type of your own. Each end is a `PgBound`: `PgBound.including(v)`, `PgBound.excluding(v)` or `PgBound.Open`, and holds its value in a vector of one:

<!-- snippet: docs/snippets/functions/library/src/library.blood#range -->
```blood
fn loans_between(state: u64, from: str, to: str) -> i64 fails { LibraryError } {
    let first = golem.sql.Date.parse(from) catch { _ => fail LibraryError.Trouble { why: "`${from}` is no date" } }
    let end = if to.is_empty() { golem.sql.PgBound.Open } else {
        let last = golem.sql.Date.parse(to) catch { _ => fail LibraryError.Trouble { why: "`${to}` is no date" } }
        golem.sql.PgBound.including(.Date(last))
    }
    let days = golem.sql.PgValue.Range { kind: .Date, from: golem.sql.PgBound.including(.Date(first)), to: end }
    let answer = golem.sql.Postgres.query(.Auto, "select count(*) from docs_loans where $1 @> at::date", [days]) catch {
        p => fail problem(p)
    }
    match answer.rows[0][0] { .Int8(n) => n, _ => 0 }
}

fn loan_days(state: u64) -> str fails { LibraryError } {
    let answer = golem.sql.Postgres.query(.Auto, "select daterange(min(at)::date, max(at)::date, '[]') from docs_loans", []) catch {
        p => fail problem(p)
    }
    // Postgres turns `[a,b]` of days into `[a,b+1)`. Each end holds its value in a vector.
    match answer.rows[0][0] {
        .Range { from: .Including(first), to: .Excluding(end), .. } =>
            "from ${first[0].text() ?? ""} until before ${end[0].text() ?? ""}",
        _ => "no loans",
    }
}
```

```shell
$ golem actor invoke 'Library("main")' loans_between '"2026-01-01"' '""'
{ ok: 1 }
$ golem actor invoke 'Library("main")' loan_days
{ ok: "from 2026-12-23 until before 2026-12-24" }
```

Postgres answers a range of days or integers in its normal form, which includes the start and excludes the end.

# PostgreSQL

`golem.sql.PostgresDb(address)` connects an agent to PostgreSQL through Golem. It is a `sql.Db` for Blood's `sql` package, with transactions, savepoints and migrations, and `golem.sql.Postgres` adds exact values, answers in parts and the words of the database. [Databases](databases.md) explains what the three databases have in common.

## A library in Postgres

After `./golem-blood add sql`:

<!-- snippet: docs/snippets/tools/src/library.blood#library -->
```blood
@derive(golem.Agent)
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
}
```

<!-- snippet: docs/snippets/tools/src/library.blood#plain -->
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

`CHANGES` and `Book` come from the [library code](databases.md#code-for-sql-db-runs-unchanged). The layer goes into `dispatch`:

<!-- snippet: docs/snippets/tools/src/main.blood#dispatch -->
```blood
/// Golem enters the component here. Each layer of a database is a `sql.Db`, and the
/// agents get the one of the `provide` that they stand in. A connection opens with
/// the first statement, so agents that use none cost nothing.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine } {
            provide { golem.sql.PostgresDb(address("LIBRARY_DATABASE")), docs_tools.Library.Live } {
                provide { golem.sql.MysqlDb(address("LEDGER_DATABASE")), docs_tools.Ledger.Live } {
                    provide { golem.sql.IgniteDb(address("SESSIONS_DATABASE")), docs_tools.Sessions.Live } {
                        provide {
                            docs_tools.Words.Live,
                            docs_tools.Editor.Live,
                            docs_tools.Budget.Live,
                            docs_tools.Journal.Live,
                            docs_tools.Shipping.Live,
                            docs_tools.KiloShipping.Live,
                            App,
                        } {
                            golem.entry.dispatch(export, state, args)
                        }
                    }
                }
            }
        }
    }
}
```

```yaml
agents:
  Library:
    env:
      LIBRARY_DATABASE: postgres://user:secret@127.0.0.1:5432/library
    initialCard:
      lowerBound:
        positive:
          - "env(?agent) @ ?agent : read : *"
          - "rdbms(?env) @ ?agent : * : library.*.*"
          - "rdbms(?env) @ ?agent : unanalyzed : database(library)"
        negative: []
      upperBound: {positive: [], negative: []}
```

```shell
$ golem agent invoke 'Library("main")' open
{ ok: 2 }
$ golem agent invoke 'Library("main")' add '{ id: 1, title: "Dune", copies: 2 }'
{ ok: undefined }
$ golem agent invoke 'Library("main")' add '{ id: 3, title: "Dune", copies: 1 }'
{ error: { tag: "Taken" } }
```

## How it differs from a direct connection

- Golem begins every transaction with the default isolation level, so `TxMode.Exclusive` fails with `sql.Error.Usage`.
- `exec_script` runs its statements in one transaction, and the script cannot begin or end transactions itself.
- A `str` is bound as `text`. For other types use `PgValue` with `golem.sql.Postgres`, whose places are written as `$1` or `?`.
- Savepoints, `TxMode.ReadOnly`, `create type` and most casts need the `unanalyzed` line of the card.

## Every Postgres type has a value

`PgValue` has a case for each type: `Int2` to `Int8`, `Float4`, `Float8`, `Numeric(str)`, `Money`, `Text`, `Varchar`, `Json`, `Jsonb`, `Bytea`, `Uuid`, `Inet`, `Date`, `Time`, `TimeTz`, `Timestamp`, `TimestampTz { time, offset }`, `Interval`, `Array`, `Range`, `Enum`, `Composite`, `Domain`, and the `pgvector` types.

<!-- snippet: docs/snippets/tools/src/library.blood#exact -->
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
$ golem agent invoke 'Library("main")' set_price '"Emma"' '"0.0000000001"'
$ golem agent invoke 'Library("main")' price '"Emma"'
{ ok: "0.0000000001" }
$ golem agent invoke 'Library("main")' set_price '"Dune"' '"12.50"'
$ golem agent invoke 'Library("main")' price '"Dune"'
{ ok: "12.5" }
```

A `Numeric` keeps every digit, but an answer has no zeros at the end, because Golem does not say how many there were.

::: warning Golem limits
- Golem cannot read an array that contains NULL, nor `jsonpath`: select `x::text` instead. A NULL array comes back as an empty one, so ask for `x is null` where that matters, and an empty array is refused as a parameter: write `'{}'::int4[]` in the SQL.
- Postgres does not take a composite value from Golem that has a NULL in it.
- Golem cannot read `infinity` as a date or time, and nothing here holds `24:00:00`.
:::

## Answers in parts

<!-- snippet: docs/snippets/tools/src/library.blood#stream -->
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

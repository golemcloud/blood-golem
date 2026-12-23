---
name: golem-add-postgres-blood
description: Connects a Blood Golem agent to PostgreSQL with `golem.sql.PostgresDb`, which implements Blood's own `sql.Db`. Use when the user asks to use Postgres, run SQL, migrate tables, use transactions or savepoints, read large results, or reuse a library written for Blood's `sql` package from a Golem agent in Blood.
---

# PostgreSQL from a Blood agent

Run `./golem-blood add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `PostgresDb(address)` layer implements `sql.Db` on Golem's own Postgres client. Code that asks for `sql.Db` (`sql"..."` queries, `sql.tx`, `sql.migrate`, `@derive(sql.Table)`) runs unchanged inside the agent, including libraries written for Blood's `sql` package. Do not use `sql.pg`: it needs sockets, which Golem does not give agents.

## What a model gets wrong

- Provide the layer in `dispatch`, next to the agents that use it. The connection opens with the first statement, so the address can come from an environment variable that `golem.yaml` sets for each agent. An agent layer then lists `sql.Db` (and `golem.sql.Postgres` for the extras) in its `needs`.
- Golem reads each statement and checks it against the agent's permission card. The default card allows the statements that Golem can read. Savepoints (and so `Within` and `sql.savepoint`), `count(..)` and most casts are "unanalyzed": without a card with the `unanalyzed` line below, they fail.
- `sql.migrate` keeps its versions in a table `schema_migrations` of the database. Two applications in one database share it: give each its own database.
- A crash in the middle of a transaction ends it: the database rolls it back, and the next statement or the commit fails with `sql.Error.Busy`. Where a transaction waits for something (a sleep, a remote call), use `sql.tx_retry(n)`, which begins again.
- `TxMode.Exclusive` fails with `sql.Error.Usage`, and `exec_script` cannot contain `begin` or `commit`.
- A statement stops the whole agent until the database answers.

## Set up

<!-- snippet: docs/snippets/tools/src/main.blood#address -->
```blood
/// The address of a database, from a variable that `golem.yaml` sets for the agent.
fn address(variable: str) -> str needs { std.sys.Env } {
    match std.sys.Env.var(variable) { .Some(url) => url, .None => "" }
}
```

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

The unit test of the component needs the layer as well: `provide { golem.Machine, golem.sql.PostgresDb(""), Library.Live, App } { assert golem.problems() == [] }`. An empty address is fine, because nothing connects.

## Statements, with Blood's package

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

`sql.Error` is short. `golem.sql.Postgres.last_problem()` has the words of the database:

<!-- snippet: docs/snippets/tools/src/library.blood#trouble -->
```blood
/// Turns an error of Blood's `sql` package into one of the library. The words of
/// the database say more, so they go along.
fn trouble(e: sql.Error) -> LibraryError needs { golem.sql.Postgres } {
    match e {
        .UniqueViolation => .Taken,
        .NotFound => .Unknown,
        .Constraint => .Out,
        _ => .Trouble { why: match golem.sql.Postgres.last_problem() {
            .Some(p) => "${std.text.show(e)}: ${p.text()}",
            .None => std.text.show(e),
        } },
    }
}
```

## Transactions

<!-- snippet: docs/snippets/tools/src/library.blood#tx -->
```blood
fn lend(state: u64, title: str, reader: str) -> i64 fails { LibraryError } {
    sql.tx { mut tx =>
        let _ = tx.exec(sql"insert into docs_loans (book, reader) select id, ${reader} from docs_books where title = ${title}")?
        tx.scalar<i64>(sql"update docs_books set copies = copies - 1 where title = ${title} returning copies")?
    } catch { e => fail trouble(e) }
}
```

Code that only knows `sql.Db` runs inside a transaction with `golem.sql.Within(tx.id())`. Its own `sql.tx` and `sql.savepoint` then become savepoints. Put the `provide` in a function of its own: Blood cannot compile it inside the closure.

<!-- snippet: docs/snippets/tools/src/library.blood#within -->
```blood
/// Runs the library code, which only knows `sql.Db`, inside the transaction `tx`.
/// Blood cannot compile the `provide` directly inside the closure of `sql.tx`.
fn lend_all_within(tx: u64, titles: Vec<str>, reader: str) -> Vec<bool> needs { sql.Db } {
    provide { golem.sql.Within(tx) } { lend_all(titles, reader) }
}
```

## After a crash: tx_retry

The body returns the database's errors as a `Result`, so that `sql.tx_retry` can see them:

<!-- snippet: docs/snippets/tools/src/library.blood#retry-body -->
```blood
/// One attempt of `lend_slowly`. The errors of the database are a value here,
/// because `sql.tx_retry` looks at them to decide whether to begin again.
fn lend_after_pause(
    mut tx: sql.Tx,
    mut io: golem.Io,
    title: str,
    reader: str,
    pause_ms: u64,
) -> Result<i64, sql.Error> needs { sql.Db, golem.Api } fails { golem.Cancelled } {
    let left = try {
        let _ = tx.exec(sql"insert into docs_loans (book, reader) select id, ${reader} from docs_books where title = ${title}")?
        tx.scalar<i64>(sql"update docs_books set copies = copies - 1 where title = ${title} returning copies")?
    } catch { e => return .Err(e) }
    golem.sleep(mut io, std.time.millis(pause_ms.to_i64()))?
    .Ok(left)
}
```

<!-- snippet: docs/snippets/tools/src/library.blood#tx-retry -->
```blood
fn lend_slowly(mut cx: golem.Cx<u64>, title: str, reader: str, pause_ms: u64) -> i64
    fails { golem.Cancelled, LibraryError }
{
    // Up to 3 attempts. A crash in the middle makes the next statement fail
    // with `sql.Error.Busy`, and then it begins again.
    sql.tx_retry(3) { mut tx => lend_after_pause(mut tx, mut cx.io, title, reader, pause_ms)? } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail trouble(e),
    }
}
```

Golem records the answer of every statement that ended, so replay does not run it again. A statement that a crash interrupts outside a transaction may run twice: use a transaction or a unique key where that matters. Test it with `golem agent simulate-crash 'Library("main")'` during the pause.

## Large answers, and exact values

`golem.sql.Postgres` takes `PgValue`s and places written as `$1` or `?`. Its `stream` reads an answer in parts; inside a transaction, close the stream before the next statement.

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

`PgValue` has a case for every Postgres type: `Numeric(str)` keeps every digit (answers lose zeros at the end: `12.50` comes back as `12.5`), `TimestampTz { time, offset }`, `Uuid`, `Jsonb`, `Array`, `Range` and more.

## Golem limits

Arrays with a NULL inside and `jsonpath` cannot be read; select `x::text`. An empty array is refused as a parameter, and a NULL array comes back empty. Postgres refuses composites with a NULL inside. `infinity` dates and `24:00:00` cannot be read.

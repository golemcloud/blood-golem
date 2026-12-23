---
name: golem-add-postgres-blood
description: Connects a Blood Golem actor (agent) to PostgreSQL with `golem.sql.PostgresDb`, which implements Blood's own `sql.Db`. Use when the user asks to use Postgres, run SQL, migrate tables, use transactions or savepoints, read large results, or reuse a library written for Blood's `sql` package from a Golem actor in Blood.
---

# PostgreSQL from a Blood actor

Run `blood run .golem-blood.blood -- add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `PostgresDb(address)` layer implements `sql.Db` on Golem's own Postgres client. Code that asks for `sql.Db` (`sql"..."` queries, `sql.tx`, `sql.migrate`, `@derive(sql.Table)`) runs unchanged inside the actor, including libraries written for Blood's `sql` package. Do not use `sql.pg`: it needs sockets, which Golem does not give actors.

## What a model gets wrong

- Provide the layer in `dispatch`, next to the actors that use it. The connection opens with the first statement, so the address can come from an environment variable that `golem.yaml` sets for each actor. An actor layer then lists `sql.Db` (and `golem.sql.Postgres` for the extras) in its `needs`.
- Plain statements need no card: the default permission card allows every statement that Golem can read. Savepoints (and so `Within` and `sql.savepoint`) and most casts are "unanalyzed" and fail with `RDBMS permission denied` unless a card allows them. An `initialCard` replaces the default card as a whole: copy all the default lines below, or the actor loses HTTP, files, config, secrets, calls to other actors and more, and add only the `unanalyzed` line.
- `sql.migrate` keeps its versions in a table `schema_migrations` of the database. Two applications in one database share it: give each its own database.
- A crash in the middle of a transaction ends it: the database rolls it back, and the next statement or the commit fails with `sql.Error.Busy`. Where a transaction waits (a sleep), use `sql.tx_retry(n)`, which begins again. It repeats the whole body, so make remote calls outside the transaction. A deferred constraint that fails at the commit also gives `Busy` (`Problem.Lost`), and retrying it is useless.
- `TxMode.Exclusive` fails with `sql.Error.Usage`, and `exec_script` cannot contain `begin` or `commit`.
- Error kinds such as `sql.Error.UniqueViolation` are read from the English message of Postgres, which Golem passes on without its code. A server with another `lc_messages` gives `sql.Error.Internal`.
- Never put a password into `golem.yaml`: write `LIBRARY_DATABASE: "{{ LIBRARY_DATABASE }}"`, which Golem fills from the shell that deploys. It is still an ordinary environment variable of the actor.
- A statement stops the whole actor until the database answers.

## Set up

The layer of the database and the layer of the actor go into one `provide` in `dispatch`:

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

`golem.yaml` sets the variable. This actor uses savepoints, so it also has a card: the default lines, then the `unanalyzed` line for its database. The actor goes under `agents:` in `golem.yaml`:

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

Deploy with the address in the shell: `LIBRARY_DATABASE=postgres://user:secret@127.0.0.1:5432/docs_functions golem deploy`. Without it the deployment fails with `missing: LIBRARY_DATABASE`.

The unit test of the component needs the layers as well. An empty address is fine, because nothing connects:

<!-- snippet: docs/snippets/functions/library/src/main_tests.blood#test -->
```blood
test "Golem takes this component" {
    provide { golem.Rt, golem.raw.Raw } {
        // An empty address is fine: nothing connects.
        provide { golem.Machine, golem.sql.PostgresDb(""), docs_library.Library.Live, App } { assert golem.problems() == [] }
    }
}
```

## Statements, with Blood's package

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

`sql.Error` is short. `golem.sql.Postgres.last_problem()` has the words of the database. The extras services fail with `golem.sql.Problem` instead, which `problem` turns into the actor's error:

<!-- snippet: docs/snippets/functions/library/src/library.blood#trouble -->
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

/// The same for the services of `golem.sql`, which fail with a `Problem`.
fn problem(p: golem.sql.Problem) -> LibraryError { .Trouble { why: p.text() } }
```

## Transactions

<!-- snippet: docs/snippets/functions/library/src/library.blood#tx -->
```blood
fn lend(state: u64, title: str, reader: str) -> i64 fails { LibraryError } {
    sql.tx { mut tx =>
        let _ = tx.exec(sql"insert into docs_loans (book, reader) select id, ${reader} from docs_books where title = ${title}")?
        tx.scalar<i64>(sql"update docs_books set copies = copies - 1 where title = ${title} returning copies")?
    } catch { e => fail trouble(e) }
}
```

Code that only knows `sql.Db` runs inside a transaction with `golem.sql.Within(tx.id())`. Its own `sql.tx` and `sql.savepoint` then become savepoints. Put the `provide` in a function of its own: Blood cannot compile it inside the closure.

<!-- snippet: docs/snippets/functions/library/src/library.blood#within -->
```blood
/// Runs the library code, which only knows `sql.Db`, inside the transaction `tx`.
/// Blood cannot compile the `provide` directly inside the closure of `sql.tx`.
fn lend_all_within(tx: u64, titles: Vec<str>, reader: str) -> Vec<bool> needs { sql.Db } {
    provide { golem.sql.Within(tx) } { lend_all(titles, reader) }
}
```

## After a crash: tx_retry

The body returns the database's errors as a `Result`, so that `sql.tx_retry` can see them:

<!-- snippet: docs/snippets/functions/library/src/library.blood#retry-body -->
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

<!-- snippet: docs/snippets/functions/library/src/library.blood#tx-retry -->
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

Golem records the answer of every statement that ended, so replay does not run it again. A statement that a crash interrupts outside a transaction may run twice: use a transaction or a unique key where that matters. Test it with `golem actor simulate-crash 'Library("main")'` during the pause.

## Large answers, and exact values

`golem.sql.Postgres` takes `PgValue`s and places written as `$1` or `?`. Its `stream` reads an answer in parts; inside a transaction, close the stream before the next statement.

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

`PgValue` has a case for every Postgres type: `Numeric(str)` keeps every digit (answers lose zeros at the end: `12.50` comes back as `12.5`), `TimestampTz { time, offset }`, `Uuid`, `Jsonb`, `Array`, `Range` and more.

A range is `PgValue.Range { kind: PgRange, from: PgBound, to: PgBound }`. `PgRange` is `Int4`, `Int8`, `Num`, `Ts`, `TsTz`, `Date` or `Custom(name)`; a bound is `PgBound.including(v)`, `PgBound.excluding(v)` or `PgBound.Open`, and holds its value in a vector of one. Postgres answers `[a,b]` of days or integers as `[a,b+1)`:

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

## Some values cannot be read

Arrays with a NULL inside and `jsonpath` cannot be read; select `x::text`. An empty array is refused as a parameter, and a NULL array comes back empty. Postgres refuses composites with a NULL inside. `infinity` dates and `24:00:00` cannot be read.

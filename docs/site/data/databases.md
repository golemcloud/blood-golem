# Databases

An actor can use PostgreSQL, MySQL and Apache Ignite through Golem, which records every answer, so a recovering actor gets the same answers again without asking the database. The layers of `golem.sql` implement Blood's own `sql.Db`, so code written for Blood's `sql` package, your own and that of libraries, runs inside an actor without a change.

## Add the packages

```shell
blood run .golem-blood.blood -- add sql
```

Run it next to the component's `package.blood`. It adds two dependencies: Blood's `sql` package, with queries, transactions, migrations and `@derive(sql.Row)`, and `golem.sql`, with a layer for each database:

| Database | Layer | Address | Extras |
| --- | --- | --- | --- |
| PostgreSQL | `golem.sql.PostgresDb(address)` | `postgres://user:secret@host:5432/db` | `golem.sql.Postgres` |
| MySQL | `golem.sql.MysqlDb(address)` | `mysql://user:secret@host:3306/db` | `golem.sql.Mysql` |
| Apache Ignite 2 | `golem.sql.IgniteDb(address)` | `ignite://host:10800` | `golem.sql.Ignite` |

Blood's own drivers, such as `sql.pg`, need network sockets, which Golem does not give actors. Use these layers instead.

## Code for `sql.Db` runs unchanged

This library knows nothing of Golem:

<!-- snippet: docs/snippets/functions/library/src/catalog.blood#catalog -->
```blood
/// A library for Blood's `sql` package. Nothing in this file knows Golem, so it
/// runs on any `sql.Db`: SQLite on a laptop, or Postgres inside an actor.
namespace docs_library;

/// A book of the library.
@derive(golem.Schema, sql.Table, Eq, Show)
@sql.Table(name: "docs_books")
pub struct Book {
    pub id: i64,
    @sql.Table(unique: true) pub title: str,
    /// How many copies are on the shelf.
    pub copies: i64,
}

/// The tables. `sql.migrate` runs each change once, in the order of `version`.
pub const CHANGES: [sql.Migration; 2] = [
    sql.Migration {
        version: 1,
        name: "books",
        up: "create table docs_books (id bigint primary key, title text not null unique, copies bigint not null check (copies >= 0), price numeric)",
    },
    sql.Migration {
        version: 2,
        name: "loans",
        up: "create table docs_loans (book bigint not null references docs_books (id), reader text not null, at timestamptz not null default now())",
    },
]

/// Lends one copy, and returns how many are left. The check of the table refuses
/// the last step below zero.
pub fn lend_one(title: str, reader: str) -> i64 needs { sql.Db } fails { sql.Error } {
    let _ = sql"insert into docs_loans (book, reader) select id, ${reader} from docs_books where title = ${title}".exec()?
    sql"update docs_books set copies = copies - 1 where title = ${title} returning copies".scalar<i64>()?
}

/// Lends what it can. Each book has a savepoint of its own, so a book that is out
/// does not undo the others.
pub fn lend_all(titles: Vec<str>, reader: str) -> Vec<bool> needs { sql.Db } {
    let lent: Vec<bool> = []
    for title in titles {
        lent.push((try lend_in_savepoint(title, reader)).is_ok())
    }
    lent
}

fn lend_in_savepoint(title: str, reader: str) needs { sql.Db } fails { sql.Error } {
    sql.savepoint() { let _ = lend_one(title, reader)? }?
}
```

An actor uses it by asking for `sql.Db`:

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

## The layer goes into `dispatch`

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

The layer of the database and the layer of the actor go into the same `provide`, and the actor gets that `sql.Db`. A connection opens with the first statement, so an actor that runs none costs nothing. When the layer ends, open streams are closed and open transactions are rolled back. A component with actors for two databases gives each its own `provide`, nested inside one another.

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

## Plain statements need no card

Golem reads each statement to find the tables that it touches, and checks them against the actor's permission card. The default card allows every statement that Golem can read, so `insert`, `select`, `update` and `delete` need nothing in `golem.yaml` but the address.

What Golem cannot read is "unanalyzed" and fails without a card that allows it: savepoints, and so `Within` and `sql.savepoint`, `count(*)` and `sum(..)` on MySQL, and the `with "CACHE_NAME=.."` of an Ignite table. The message is `RDBMS permission denied`. An `initialCard` replaces the default card as a whole, so it repeats the default lines; without them the actor loses HTTP, files, config, secrets, calls to other actors and more. The last line allows what is unanalyzed in one database. The actor goes under `agents:` in `golem.yaml`:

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

Golem fills `{{ LIBRARY_DATABASE }}` from the environment of the shell that runs `golem deploy`, so the password stays out of `golem.yaml`:

```shell
LIBRARY_DATABASE=postgres://user:secret@127.0.0.1:5432/library golem deploy
```

Without the variable, the deployment fails with `missing: LIBRARY_DATABASE`. The value is still an ordinary environment variable of the actor, and `golem component get` shows it with the password.

## Transactions

`sql.tx` begins a transaction, commits it when the block ends, and rolls it back when the block fails:

<!-- snippet: docs/snippets/functions/library/src/library.blood#tx -->
```blood
fn lend(state: u64, title: str, reader: str) -> i64 fails { LibraryError } {
    sql.tx { mut tx =>
        let _ = tx.exec(sql"insert into docs_loans (book, reader) select id, ${reader} from docs_books where title = ${title}")?
        tx.scalar<i64>(sql"update docs_books set copies = copies - 1 where title = ${title} returning copies")?
    } catch { e => fail trouble(e) }
}
```

### Library code inside a transaction: `Within`

`golem.sql.Within(tx.id())` is a `sql.Db` that runs everything in the transaction `tx`, so code that only knows `sql.Db` can take part. A `sql.tx` or `sql.savepoint` in that code becomes a savepoint. Blood cannot compile the `provide` directly inside the closure of `sql.tx`, so it stands in a function of its own:

<!-- snippet: docs/snippets/functions/library/src/library.blood#within -->
```blood
/// Runs the library code, which only knows `sql.Db`, inside the transaction `tx`.
/// Blood cannot compile the `provide` directly inside the closure of `sql.tx`.
fn lend_all_within(tx: u64, titles: Vec<str>, reader: str) -> Vec<bool> needs { sql.Db } {
    provide { golem.sql.Within(tx) } { lend_all(titles, reader) }
}
```

<!-- snippet: docs/snippets/functions/library/src/library.blood#lend-all -->
```blood
fn lend_all(state: u64, titles: Vec<str>, reader: str) -> Vec<bool> fails { LibraryError } {
    sql.tx { mut tx => lend_all_within(tx.id(), titles, reader) } catch { e => fail trouble(e) }
}
```

```shell
$ golem actor invoke 'Library("main")' lend_all '["Dune", "Emma", "Dune"]' '"cy"'
{ ok: [true, false, true] }
```

`Emma` had no copy left; its savepoint was rolled back, and the other two loans stay. Only Postgres has savepoints here. `Within` does not see savepoints that the inner code makes with SQL of its own, so do not call them `sp_1`, `sp_2` and so on.

### After a crash: `sql.tx_retry`

A transaction does not survive a crash of the actor. The database rolls it back, and the next statement or the commit fails with `sql.Error.Busy`. That matters where a transaction waits for something else, such as a sleep. `sql.tx_retry(n)` then begins again, up to `n` times. Its body returns the database's errors as a `Result`, so that `tx_retry` can look at them:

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

`golem actor simulate-crash 'Library("main")'` during the pause shows it: the call ends after two pauses, and the book has one copy less, not two.

`tx_retry` runs the whole body again, with everything in it. Make remote calls, HTTP requests and calls to other actors before or after the transaction, not inside it. And it cannot tell a crash from a deferred constraint that fails at the commit: Golem reports both as `sql.Error.Busy`, with `Problem.Lost` from `last_problem()`, so `tx_retry` begins again in vain and ends with `Busy`.

::: warning
Golem records the answer of every statement that has ended, so replay does not run it again. A statement that a crash interrupts outside a transaction may run twice. Use a transaction or a unique key where that matters.
:::

## Large answers come in parts

`stream` of the extras service reads an answer in parts. Inside a transaction, close the stream before the next statement: until then, everything else in that transaction fails with `Problem.StreamOpen`.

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

## Exact values

Blood's `sql` package knows a few general types. The extras services take and return the database's own values: `PgValue`, `MysqlValue` and `IgniteValue`, with every type of the database, such as decimal numbers as text, dates with time zones, UUIDs and arrays:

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

`scope` is `.Auto`, or `.In(tx.id())` inside `sql.tx`. Inside `Within`, take the id that `Within` got. `golem.sql.Date`, `Time` and `Timestamp` hold dates and times beyond the year 2262, and print as the database does.

## The words of the database

`sql.Error` is short. `last_problem()` of the extras service returns the last problem of the layer, with the words of the database. The library turns both into an error of its own, `LibraryError` ([PostgreSQL](postgres.md) shows it), which callers of the actor see. The extras services, such as `golem.sql.Postgres.query`, fail with a `golem.sql.Problem` instead of a `sql.Error`, and `problem` turns that one:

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

## A statement stops the actor until the database answers

- Golem waits for each answer, and the actor does nothing else meanwhile.
- `sql.migrate` keeps its versions in a table `schema_migrations`. Two applications in one database share it, and the second one fails with `MigrationMismatch`. Give each application its own database. MySQL does not support `sql.migrate`.
- Golem 1.6 runs the calls of an actor one after another. Once they overlap, a call that waits in a transaction can lock a row that another call of the same actor wants, and then neither goes on. Do not wait while a transaction holds locks, or give the connection a `lock_timeout`.

Each database has its own page: [PostgreSQL](postgres.md), [MySQL](mysql.md), [Apache Ignite](ignite.md).

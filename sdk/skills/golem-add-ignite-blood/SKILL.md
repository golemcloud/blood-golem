---
name: golem-add-ignite-blood
description: Connects a Blood Golem agent to Apache Ignite 2 with `golem.sql.IgniteDb`, which implements Blood's own `sql.Db`. Use when the user asks to use Apache Ignite, an Ignite cache through SQL, or Ignite's thin client from a Golem agent in Blood.
---

# Apache Ignite from a Blood agent

Run `./golem-blood add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `IgniteDb(address)` layer implements `sql.Db` on Golem's Ignite 2 thin client. Code that asks for `sql.Db` (`sql"..."` queries, `@derive(sql.Row)`) runs unchanged inside the agent, including libraries written for Blood's `sql` package. The address has the form `ignite://host:10800`.

## What a model gets wrong

- Blood's `sql` package does not know Ignite, so the layer says that it is SQLite, which writes names and parameters the same way. What Ignite lacks fails with `sql.Error.Syntax`, such as `returning` and `on conflict`.
- Ignite answers with the names of the columns in capital letters. A `@derive(sql.Row)` struct needs `@sql.Row(column: "USER_NAME")` on each field.
- A table needs the name of its cache: `create table .. with "CACHE_NAME=docs_sessions"`.
- Do not plan on transactions that change data. Ignite 2 refuses `insert`, `update` and `delete` inside a transaction, unless its server runs with `-DIGNITE_ALLOW_DML_INSIDE_TRANSACTION=true`: `DML statements are not allowed inside a transaction over cache(s) with TRANSACTIONAL atomicity mode`. Only tables with `ATOMICITY=TRANSACTIONAL` take part in transactions at all. Savepoints, `TxMode.Exclusive` and `TxMode.ReadOnly` fail with `sql.Error.Usage`.
- Golem remembers only in memory how an Ignite transaction ended. When a commit fails or a crash of Golem interrupts it, Golem cannot find out, and the agent does not go on.
- Dates shift by a day when the Ignite server does not run in UTC.

## The agent

<!-- snippet: docs/snippets/tools/src/sessions.blood#sessions -->
```blood
/// A row of `docs_sessions`. Ignite answers with the names of the columns in
/// capital letters.
@derive(golem.Schema, sql.Row, Eq, Show)
pub struct Session {
    @sql.Row(column: "ID") pub id: str,
    @sql.Row(column: "USER_NAME") pub user_name: str,
}

@derive(golem.Agent)
pub service Sessions {
    fn new(name: str) -> u64

    fn open(state: u64) fails { SessionTrouble }
    fn start(state: u64, user: str, id: str) fails { SessionTrouble }
    fn finish(state: u64, id: str) -> bool fails { SessionTrouble }
    fn of(state: u64, user: str) -> Vec<Session> fails { SessionTrouble }
}

fn session_trouble(e: sql.Error) -> SessionTrouble needs { golem.sql.Ignite } {
    SessionTrouble { why: match golem.sql.Ignite.last_problem() { .Some(p) => p.text(), .None => std.text.show(e) } }
}

/// A table of Ignite needs the name of its cache.
const SESSIONS_TABLE: str = """
    create table if not exists docs_sessions (id varchar primary key, user_name varchar not null)
    with "CACHE_NAME=docs_sessions"
"""

pub layer Sessions.Live: Sessions needs { golem.Api, sql.Db, golem.sql.Ignite } {
    fn new(name: str) -> u64 { 0 }

    fn open(state: u64) fails { SessionTrouble } {
        let _ = sql.exec(SESSIONS_TABLE, []) catch { e => fail session_trouble(e) }
    }

    fn start(state: u64, user: str, id: str) fails { SessionTrouble } {
        let _ = sql"insert into docs_sessions (id, user_name) values (${id}, ${user})".exec() catch {
            e => fail session_trouble(e)
        }
    }

    fn finish(state: u64, id: str) -> bool fails { SessionTrouble } {
        let removed = sql"delete from docs_sessions where id = ${id}".exec() catch { e => fail session_trouble(e) }
        removed > 0
    }

    fn of(state: u64, user: str) -> Vec<Session> fails { SessionTrouble } {
        sql"select id, user_name from docs_sessions where user_name = ${user} order by id".query_as<Session>() catch {
            e => fail session_trouble(e)
        }
    }
}
```

Provide `golem.sql.IgniteDb(address)` in `dispatch`, around the layers that use it, and list `sql.Db` (and `golem.sql.Ignite` for the extras) in their `needs`. The connection opens with the first statement:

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

## golem.yaml

```yaml
agents:
  Sessions:
    env:
      SESSIONS_DATABASE: ignite://127.0.0.1:10800
    initialCard:
      lowerBound:
        positive:
          - "env(?agent) @ ?agent : read : *"
          - "rdbms(?env) @ ?agent : * : *.*.*"
          - "rdbms(?env) @ ?agent : unanalyzed : database(default)"
        negative: []
      upperBound: {positive: [], negative: []}
```

## Exact values and large answers

`golem.sql.Ignite.query(.Auto, text, params)` takes and returns `IgniteValue`s, such as `Long`, `Int`, `Short`, `Char` (one UTF-16 unit), `Decimal`, `Date` and `Uuid`; places are `?`. `golem.sql.Ignite.stream(..)` reads an answer in parts: `while rows.next()? is .Some(part) { .. }`, and `defer golem.sql.IgniteStream.close(move rows)`.

`golem.sql.Ignite.last_problem()` has the words of Ignite, such as `Duplicate key during INSERT [key=s-1]`; `sql.Error` alone only says `UniqueViolation`. A statement stops the whole agent until Ignite answers.

## Try it

```shell
golem agent invoke 'Sessions("main")' open
golem agent invoke 'Sessions("main")' start '"ann"' '"s-1"'
golem agent invoke 'Sessions("main")' of '"ann"'     # [{ id: "s-1", userName: "ann" }]
```

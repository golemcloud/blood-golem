---
name: golem-add-ignite-blood
description: Connects a Blood Golem actor (agent) to Apache Ignite 2 with `golem.sql.IgniteDb`, which implements Blood's own `sql.Db`. Use when the user asks to use Apache Ignite, an Ignite cache through SQL, or Ignite's thin client from a Golem actor in Blood.
---

# Apache Ignite from a Blood actor

Run `blood run .golem-blood.blood -- add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `IgniteDb(address)` layer implements `sql.Db` on Golem's Ignite 2 thin client. Code that asks for `sql.Db` (`sql"..."` queries, `@derive(sql.Row)`) runs unchanged inside the actor, including libraries written for Blood's `sql` package. The address has the form `ignite://host:10800`.

## What a model gets wrong

- Blood's `sql` package does not know Ignite, so the layer says that it is SQLite, which writes names and parameters the same way. What Ignite lacks fails with `sql.Error.Syntax`, such as `returning` and `on conflict`.
- Ignite answers with the names of the columns in capital letters. A `@derive(sql.Row)` struct needs `@sql.Row(column: "USER_NAME")` on each field.
- A table needs the name of its cache: `create table .. with "CACHE_NAME=docs_sessions"`.
- Do not plan on transactions that change data. Ignite 2 refuses `insert`, `update` and `delete` inside a transaction, unless its server runs with `-DIGNITE_ALLOW_DML_INSIDE_TRANSACTION=true`: `DML statements are not allowed inside a transaction over cache(s) with TRANSACTIONAL atomicity mode`. Only tables with `ATOMICITY=TRANSACTIONAL` take part in transactions at all. Savepoints, `TxMode.Exclusive` and `TxMode.ReadOnly` fail with `sql.Error.Usage`.
- Golem remembers only in memory how an Ignite transaction ended. When a commit fails or a crash of Golem interrupts it, Golem cannot find out, and the actor does not go on.
- Dates shift by a day when the Ignite server does not run in UTC.

## The actor

<!-- snippet: docs/snippets/functions/sessions/src/sessions.blood#sessions -->
```blood
/// A row of `docs_sessions`. Ignite answers with the names of the columns in
/// capital letters.
@derive(golem.Schema, sql.Row, Eq, Show)
pub struct Session {
    @sql.Row(column: "ID") pub id: str,
    @sql.Row(column: "USER_NAME") pub user_name: str,
}

@derive(golem.Actor)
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

## Provide it

The layer of the database and the layer of the actor go into one `provide` in `dispatch`. The connection opens with the first statement:

<!-- snippet: docs/snippets/functions/sessions/src/main.blood#main -->
```blood
/// The entry point of the component.
namespace docs_sessions.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_sessions.Sessions } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } { docs_sessions.Sessions.serve(mut call)? }
}

/// The address of the database, from a variable that `golem.yaml` sets for the actor.
fn address() -> str needs { std.sys.Env } {
    match std.sys.Env.var("SESSIONS_DATABASE") { .Some(url) => url, .None => "" }
}

/// Golem enters the component here. `IgniteDb` is the `sql.Db` of the layers inside it.
/// Its connection opens with the first statement.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine } {
            provide { golem.sql.IgniteDb(address()), docs_sessions.Sessions.Live, App } {
                golem.entry.dispatch(export, state, args)
            }
        }
    }
}
```

## golem.yaml

Plain statements need no card: the default one allows every statement that Golem can read. Golem cannot read the `with "CACHE_NAME=.."` of `create table`, which fail with `RDBMS permission denied` without a card. An `initialCard` replaces the default card as a whole, so copy all the default lines, or the actor loses HTTP, files, config, secrets, calls to other actors and more; then add the `unanalyzed` line for the database. The actor goes under `agents:` in `golem.yaml`:

<!-- snippet: docs/snippets/functions/golem.yaml#sessions-agent -->
```yaml
Sessions:
  env:
    SESSIONS_DATABASE: "{{ SESSIONS_DATABASE }}"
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
        - "rdbms(?env) @ ?agent : unanalyzed : database(default)"
      negative: []
    upperBound: {positive: [], negative: []}
```

Never write a password into `golem.yaml`. Golem fills `{{ SESSIONS_DATABASE }}` from the shell that deploys, `SESSIONS_DATABASE=ignite://127.0.0.1:10800 golem deploy`, and fails with `missing: SESSIONS_DATABASE` without it. It is still an ordinary environment variable of the actor.

## Exact values and large answers

`golem.sql.Ignite.query(.Auto, text, params)` takes and returns `IgniteValue`s, such as `Long`, `Int`, `Short`, `Char` (one UTF-16 unit), `Decimal`, `Date` and `Uuid`; places are `?`. `golem.sql.Ignite.stream(..)` reads an answer in parts: `while rows.next()? is .Some(part) { .. }`, and `defer golem.sql.IgniteStream.close(move rows)`.

`golem.sql.Ignite.last_problem()` has the words of Ignite, such as `Duplicate key during INSERT [key=s-1]`; `sql.Error` alone only says `UniqueViolation`. A statement stops the whole actor until Ignite answers.

## Try it

```shell
golem actor invoke 'Sessions("main")' open
golem actor invoke 'Sessions("main")' start '"ann"' '"s-1"'
golem actor invoke 'Sessions("main")' of '"ann"'     # [{ id: "s-1", userName: "ann" }]
```

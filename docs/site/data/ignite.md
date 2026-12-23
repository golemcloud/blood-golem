# Apache Ignite

`golem.sql.IgniteDb(address)` connects an actor to an Apache Ignite 2 cluster through Golem's thin client. It is a `sql.Db` for Blood's `sql` package, and `golem.sql.Ignite` adds Ignite's own values, answers in parts and the words of Ignite's errors. [Databases](databases.md) explains what the three databases have in common.

## Sessions in Ignite

After `blood run .golem-blood.blood -- add sql`:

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

The layer goes into `dispatch`, in one `provide` with the actor:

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

`golem.yaml` sets the variable for the actor. Plain statements need nothing else. Golem cannot read the `with "CACHE_NAME=.."` of `create table`, so this actor needs a card: the default lines, because a card replaces the default one, and one line for what Golem cannot read ([Databases](databases.md#plain-statements-need-no-card) explains it). The actor goes under `agents:` in `golem.yaml`:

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

Golem fills `{{ SESSIONS_DATABASE }}` from the shell that deploys: `SESSIONS_DATABASE=ignite://127.0.0.1:10800 golem deploy`. The actor still gets an ordinary environment variable.

```shell
$ golem actor invoke 'Sessions("main")' open
$ golem actor invoke 'Sessions("main")' start '"ann"' '"s-1"'
$ golem actor invoke 'Sessions("main")' start '"bob"' '"s-1"'
{ error: { why: "server error (status 1): 23000: Duplicate key during INSERT [key=s-1]" } }
$ golem actor invoke 'Sessions("main")' of '"ann"'
{ ok: [{ id: "s-1", userName: "ann" }] }
```

## How Ignite differs

- Blood's `sql` package does not know Ignite, so the layer says that it is SQLite, which writes names and parameters in the same way. What Ignite does not have fails with `sql.Error.Syntax`, such as `returning` and `on conflict`.
- The names of columns come back in capital letters, so a `@derive(sql.Row)` struct names them with `@sql.Row(column: "ID")`.
- A table that SQL creates needs the name of its cache: `with "CACHE_NAME=docs_sessions"`.
- `golem.sql.Ignite.query` takes and returns `IgniteValue`: `Long`, `Int`, `Short`, `Byte`, `Char` (one UTF-16 unit, as in Java), `Double`, `Decimal(str)`, `Text`, `Uuid`, `Date`, `Time`, `Timestamp` and `Bytes`. Places are `?`.

## Transactions cannot change data

Only tables with `"ATOMICITY=TRANSACTIONAL"` take part in transactions. But Ignite 2 refuses `insert`, `update` and `delete` inside a transaction, unless its servers run with the system property `-DIGNITE_ALLOW_DML_INSIDE_TRANSACTION=true`:

```text
50000: DML statements are not allowed inside a transaction over cache(s) with TRANSACTIONAL atomicity mode
```

Savepoints, `TxMode.Exclusive` and `TxMode.ReadOnly` fail with `sql.Error.Usage`.

::: warning A failed commit stops the actor
- Golem remembers only in memory how an Ignite transaction ended. When the commit itself fails, or a crash of Golem interrupts it, Golem cannot find out, and the actor does not go on.
- Dates shift by a day when the Ignite server does not run in UTC.
:::

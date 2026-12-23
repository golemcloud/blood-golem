---
name: golem-add-mysql-blood
description: Connects a Blood Golem actor (agent) to MySQL with `golem.sql.MysqlDb`, which implements Blood's own `sql.Db`. Use when the user asks to use MySQL or MariaDB-style SQL, run queries or transactions, store exact decimal amounts, or reuse a library written for Blood's `sql` package from a Golem actor in Blood.
---

# MySQL from a Blood actor

Run `blood run .golem-blood.blood -- add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `MysqlDb(address)` layer implements `sql.Db` on Golem's own MySQL client. Code that asks for `sql.Db` (`sql"..."` queries, `sql.tx`, `@derive(sql.Row)`) runs unchanged inside the actor, including libraries written for Blood's `sql` package. The address has the form `mysql://user:secret@host:3306/database`.

## What a model gets wrong

- Provide `golem.sql.MysqlDb(address)` in `dispatch`, around the actor layers that use it, and list `sql.Db` (and `golem.sql.Mysql` for the extras) in the `needs` of those layers. The connection opens with the first statement, so the address can come from an environment variable that `golem.yaml` sets for the actor. Several databases in one component each get their own nested `provide`: an actor gets the `sql.Db` of the `provide` it stands in.
- `sql.migrate` refuses MySQL with `sql.Error.Usage`. Create tables with `create table if not exists`.
- Savepoints fail with `sql.Error.Usage`, so `sql.savepoint` and `golem.sql.Within` with savepoints do not work; so do `TxMode.Exclusive` and `TxMode.ReadOnly`.
- `create table` and other DDL commit the transaction they stand in, as everywhere in MySQL.
- A deadlock or a lock timeout ends the whole transaction: everything after it in the transaction fails with `sql.Error.Transaction`, even when you ignored the error.
- Golem keeps a table `golem_transactions` in the database, to find out after a crash whether a commit happened. When a crash interrupts a commit before MySQL saw it, Golem asks again and again, and the actor does not go on.
- `exec_script` does not undo its first statements when a later one fails.
- Blood's `sql` package has no decimal type. Use `golem.sql.Mysql` with `MysqlValue.Decimal("12.50")` for exact amounts; places are `?`.

## The actor

<!-- snippet: docs/snippets/functions/ledger/src/ledger.blood#ledger -->
```blood
@derive(golem.Actor)
pub service Ledger {
    fn new(name: str) -> u64

    fn open(state: u64) fails { LedgerTrouble }

    /// Moves an amount such as `"12.50"` from one account to the other, in one transaction.
    fn transfer(state: u64, from: str, to: str, amount: str) fails { LedgerTrouble }

    /// The sum of an account, exact to the cent.
    fn balance(state: u64, account: str) -> str fails { LedgerTrouble }

    /// How many entries an account has.
    fn entries(state: u64, account: str) -> i64 fails { LedgerTrouble }
}

fn ledger_trouble(e: sql.Error) -> LedgerTrouble needs { golem.sql.Mysql } {
    LedgerTrouble { why: match golem.sql.Mysql.last_problem() { .Some(p) => p.text(), .None => std.text.show(e) } }
}

/// Two entries that add up to zero. `golem.sql.Mysql` sends the amount as a
/// `decimal`, which Blood's `sql` package has no type for.
fn book_both(tx: u64, from: str, to: str, amount: str) needs { golem.sql.Mysql } fails { golem.sql.Problem } {
    let text = "insert into docs_entries (account, amount) values (?, ?), (?, -1 * ?)"
    let _ = golem.sql.Mysql.execute(.In(tx), text, [.Text(to.clone()), .Decimal(amount.clone()), .Text(from.clone()), .Decimal(amount.clone())])?
}

pub layer Ledger.Live: Ledger needs { golem.Api, sql.Db, golem.sql.Mysql } {
    fn new(name: str) -> u64 { 0 }

    fn open(state: u64) fails { LedgerTrouble } {
        let _ = sql"create table if not exists docs_entries (account varchar(64) not null, amount decimal(12, 2) not null)".exec() catch {
            e => fail ledger_trouble(e)
        }
    }

    fn transfer(state: u64, from: str, to: str, amount: str) fails { LedgerTrouble } {
        sql.tx { mut tx =>
            book_both(tx.id(), from, to, amount) catch { p => fail p.kind() }
        } catch { e => fail ledger_trouble(e) }
    }

    fn balance(state: u64, account: str) -> str fails { LedgerTrouble } {
        let answer = golem.sql.Mysql.query(.Auto, "select coalesce(sum(amount), 0) from docs_entries where account = ?", [.Text(account.clone())]) catch {
            p => fail LedgerTrouble { why: p.text() }
        }
        match answer.rows[0][0] { .Decimal(digits) => digits.clone(), other => std.text.show(other) }
    }

    fn entries(state: u64, account: str) -> i64 fails { LedgerTrouble } {
        sql"select count(*) from docs_entries where account = ${account}".scalar<i64>() catch { e => fail ledger_trouble(e) }
    }
}
```

`MysqlValue` has a case for each MySQL type: `Int`, `UInt`, `Decimal(str)`, `Text`, `Date`, `Timestamp` and more. A `decimal(12, 2)` column rounds `12.505` to `12.51`, as MySQL does.

## Provide it

The layer of the database and the layer of the actor go into one `provide` in `dispatch`. The connection opens with the first statement:

<!-- snippet: docs/snippets/functions/ledger/src/main.blood#main -->
```blood
/// The entry point of the component.
namespace docs_ledger.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_ledger.Ledger } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } { docs_ledger.Ledger.serve(mut call)? }
}

/// The address of the database, from a variable that `golem.yaml` sets for the actor.
fn address() -> str needs { std.sys.Env } {
    match std.sys.Env.var("LEDGER_DATABASE") { .Some(url) => url, .None => "" }
}

/// Golem enters the component here. `MysqlDb` is the `sql.Db` of the layers inside it.
/// Its connection opens with the first statement.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine } {
            provide { golem.sql.MysqlDb(address()), docs_ledger.Ledger.Live, App } {
                golem.entry.dispatch(export, state, args)
            }
        }
    }
}
```

## golem.yaml

Plain statements need no card: the default one allows every statement that Golem can read. Golem cannot read `count(*)` or `coalesce(sum(..))`, which fail with `RDBMS permission denied` without a card. An `initialCard` replaces the default card as a whole, so copy all the default lines, or the actor loses HTTP, files, config, secrets, calls to other actors and more; then add the `unanalyzed` line for the database. The actor goes under `agents:` in `golem.yaml`:

<!-- snippet: docs/snippets/functions/golem.yaml#ledger-agent -->
```yaml
# Golem fills `{{ NAME }}` from the environment of the shell that deploys, so the
# password stays out of this file. The actor still gets an ordinary variable.
# A card replaces the default one, so it repeats the default lines. The last line
# lets the actor run what Golem cannot read, such as savepoints and `count(*)`.
Ledger:
  env:
    LEDGER_DATABASE: "{{ LEDGER_DATABASE }}"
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
        - "rdbms(?env) @ ?agent : unanalyzed : database(golem_test)"
      negative: []
    upperBound: {positive: [], negative: []}
```

Never write a password into `golem.yaml`. Golem fills `{{ LEDGER_DATABASE }}` from the shell that deploys, `LEDGER_DATABASE=mysql://user:secret@127.0.0.1:3306/ledger golem deploy`, and fails with `missing: LEDGER_DATABASE` without it. It is still an ordinary environment variable of the actor.

Golem reads each statement to check it against the card; what it cannot read needs the `unanalyzed` line.

## Crashes and errors

A transaction does not survive a crash of the actor: MySQL rolls it back, and the next statement or the commit fails with `sql.Error.Busy`. `sql.tx_retry(3) { mut tx => .. }` begins again (see golem-add-postgres-blood for the shape of its body). It repeats the whole body, so make remote calls outside the transaction. Golem records the answers of statements that ended, so replay does not run them again; one that a crash interrupts outside a transaction may run twice.

`sql.Error` is short; `golem.sql.Mysql.last_problem()` has the code and the words of MySQL, such as `1062 (23000): Duplicate entry ..`. A statement stops the whole actor until the database answers.

## Try it

```shell
golem actor invoke 'Ledger("main")' open
golem actor invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"12.50"'
golem actor invoke 'Ledger("main")' balance '"bob"'       # "12.50"
```

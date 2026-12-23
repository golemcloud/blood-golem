---
name: golem-add-mysql-blood
description: Connects a Blood Golem agent to MySQL with `golem.sql.MysqlDb`, which implements Blood's own `sql.Db`. Use when the user asks to use MySQL or MariaDB-style SQL, run queries or transactions, store exact decimal amounts, or reuse a library written for Blood's `sql` package from a Golem agent in Blood.
---

# MySQL from a Blood agent

Run `./golem-blood add sql` next to the component's `package.blood`. It adds Blood's `sql` package and `golem.sql`, whose `MysqlDb(address)` layer implements `sql.Db` on Golem's own MySQL client. Code that asks for `sql.Db` (`sql"..."` queries, `sql.tx`, `@derive(sql.Row)`) runs unchanged inside the agent, including libraries written for Blood's `sql` package. The address has the form `mysql://user:secret@host:3306/database`.

## What a model gets wrong

- Provide `golem.sql.MysqlDb(address)` in `dispatch`, around the agent layers that use it, and list `sql.Db` (and `golem.sql.Mysql` for the extras) in the `needs` of those layers. The connection opens with the first statement, so the address can come from an environment variable that `golem.yaml` sets for the agent. Several databases in one component each get their own nested `provide`: an agent gets the `sql.Db` of the `provide` it stands in.
- `sql.migrate` refuses MySQL with `sql.Error.Usage`. Create tables with `create table if not exists`.
- Savepoints fail with `sql.Error.Usage`, so `sql.savepoint` and `golem.sql.Within` with savepoints do not work; so do `TxMode.Exclusive` and `TxMode.ReadOnly`.
- `create table` and other DDL commit the transaction they stand in, as everywhere in MySQL.
- A deadlock or a lock timeout ends the whole transaction: everything after it in the transaction fails with `sql.Error.Transaction`, even when you ignored the error.
- Golem keeps a table `golem_transactions` in the database, to find out after a crash whether a commit happened. When a crash interrupts a commit before MySQL saw it, Golem asks again and again, and the agent does not go on.
- `exec_script` does not undo its first statements when a later one fails.
- Blood's `sql` package has no decimal type. Use `golem.sql.Mysql` with `MysqlValue.Decimal("12.50")` for exact amounts; places are `?`.

## The agent

<!-- snippet: docs/snippets/tools/src/ledger.blood#ledger -->
```blood
@derive(golem.Agent)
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
  Ledger:
    env:
      LEDGER_DATABASE: mysql://user:secret@127.0.0.1:3306/ledger
    initialCard:
      lowerBound:
        positive:
          - "env(?agent) @ ?agent : read : *"
          - "rdbms(?env) @ ?agent : * : ledger.*.*"
          - "rdbms(?env) @ ?agent : unanalyzed : database(ledger)"
        negative: []
      upperBound: {positive: [], negative: []}
```

Golem reads each statement to check it against the card; what it cannot read needs the `unanalyzed` line.

## Crashes and errors

A transaction does not survive a crash of the agent: MySQL rolls it back, and the next statement or the commit fails with `sql.Error.Busy`. `sql.tx_retry(3) { mut tx => .. }` begins again (see golem-add-postgres-blood for the shape of its body). Golem records the answers of statements that ended, so replay does not run them again; one that a crash interrupts outside a transaction may run twice.

`sql.Error` is short; `golem.sql.Mysql.last_problem()` has the code and the words of MySQL, such as `1062 (23000): Duplicate entry ..`. A statement stops the whole agent until the database answers.

## Try it

```shell
golem agent invoke 'Ledger("main")' open
golem agent invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"12.50"'
golem agent invoke 'Ledger("main")' balance '"bob"'       # "12.50"
```

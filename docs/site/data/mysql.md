# MySQL

`golem.sql.MysqlDb(address)` connects an agent to MySQL through Golem. It is a `sql.Db` for Blood's `sql` package, and `golem.sql.Mysql` adds exact values such as decimals, answers in parts and the codes of MySQL's errors. [Databases](databases.md) explains what the three databases have in common.

## Accounts with exact amounts

After `./golem-blood add sql`:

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

The layer goes into `dispatch`, around the agents that use it:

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

```shell
$ golem agent invoke 'Ledger("main")' open
$ golem agent invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"12.50"'
$ golem agent invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"0.05"'
$ golem agent invoke 'Ledger("main")' balance '"bob"'
{ ok: "12.55" }
$ golem agent invoke 'Ledger("main")' balance '"alice"'
{ ok: "-12.55" }
```

Blood's `sql` package has no decimal type, so `book_both` sends the amounts as `MysqlValue.Decimal`. A `decimal(12, 2)` column rounds `12.505` to `12.51`, as MySQL always does. `MysqlValue` also has `Int`, `UInt`, `Double`, `Text`, `Bytes`, `Date`, `DateTime`, `Timestamp`, `Time`, `Year`, `Enum`, `Set`, `Bit` and `Json`.

## How it differs from a direct connection

- `sql.migrate` fails with `sql.Error.Usage` for MySQL. Create tables with `create table if not exists`.
- Savepoints fail with `sql.Error.Usage`, because MySQL refuses them in the form in which Golem sends them. So do `TxMode.Exclusive` and `TxMode.ReadOnly`.
- `create table` and other DDL commit the transaction that they stand in, as everywhere in MySQL. The layer does not notice that.
- A deadlock or a lock that waits too long ends the whole transaction. Everything after it in the transaction fails with `sql.Error.Transaction`, also when your code has ignored the error, so the rest cannot commit alone.
- `exec_script` does not undo its first statements when a later one fails.
- Golem keeps a table `golem_transactions` in the database, to find out after a crash whether a commit happened.

::: warning Golem limit
When a crash of Golem interrupts a commit before MySQL has seen it, Golem asks for its outcome again and again, and the agent does not go on.
:::

## Errors have MySQL's codes

`golem.sql.Mysql.last_problem()` returns the last problem with the code and the words of MySQL, such as `1062 (23000): Duplicate entry ..`, while `sql.Error` only says `UniqueViolation`.

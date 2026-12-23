# MySQL

`golem.sql.MysqlDb(address)` connects an actor to MySQL through Golem. It is a `sql.Db` for Blood's `sql` package, and `golem.sql.Mysql` adds exact values such as decimals, answers in parts and the codes of MySQL's errors. [Databases](databases.md) explains what the three databases have in common.

## Accounts with exact amounts

After `blood run .golem-blood.blood -- add sql`:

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

The layer goes into `dispatch`, in one `provide` with the actor:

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

`golem.yaml` sets the variable for the actor. Plain statements need nothing else. Golem cannot read `count(*)` and `coalesce(sum(..))` on MySQL, so this actor needs a card: the default lines, because a card replaces the default one, and one line for what Golem cannot read ([Databases](databases.md#plain-statements-need-no-card) explains it). The actor goes under `agents:` in `golem.yaml`:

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

Golem fills `{{ LEDGER_DATABASE }}` from the shell that deploys: `LEDGER_DATABASE=mysql://user:secret@127.0.0.1:3306/ledger golem deploy`. The actor still gets an ordinary environment variable.

```shell
$ golem actor invoke 'Ledger("main")' open
$ golem actor invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"12.50"'
$ golem actor invoke 'Ledger("main")' transfer '"alice"' '"bob"' '"0.05"'
$ golem actor invoke 'Ledger("main")' balance '"bob"'
{ ok: "12.55" }
$ golem actor invoke 'Ledger("main")' balance '"alice"'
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

::: warning A crash during a commit can stop the actor
When a crash of Golem interrupts a commit before MySQL has seen it, Golem asks for its outcome again and again, and the actor does not go on.
:::

## Errors have MySQL's codes

`golem.sql.Mysql.last_problem()` returns the last problem with the code and the words of MySQL, such as `1062 (23000): Duplicate entry ..`, while `sql.Error` only says `UniqueViolation`.

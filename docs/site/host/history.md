# History

Golem keeps the whole history of every agent in its oplog: each invocation, each host call with its result, each log line. You can read and search it, take back invocations, and fork an agent into a copy that remembers everything up to a point, from the command line or from another agent.

## Reading the log of a ledger

A ledger keeps a balance and writes each deposit to its log. An auditor reads the logs of ledgers:

<!-- snippet: docs/snippets/host/src/ledger.blood#id -->
```blood
/// The id of a ledger, from the name of the component and the agent.
fn ledger_id(account: str) -> golem.core.types.AgentId needs { golem.Api } fails { Refused } {
    match golem.agent_id("docs:host", "Ledger(${std.json.encode(account)})") {
        .Some(id) => id,
        .None => fail Refused { why: "no component docs:host" },
    }
}
```

<!-- snippet: docs/snippets/host/src/ledger.blood#read -->
```blood
fn invocations(state: str, ledger: str) -> Vec<(u64, str)> fails { Refused } {
    let found: Vec<(u64, str)> = []
    let id = ledger_id(ledger)?
    golem.read_log(id, 1) { index, entry =>
        if entry is .AgentInvocationFinished(done) && done.method_name is .Some(name) {
            found.push((index, name.clone()))
        }
        true
    } catch { e => fail log_refused(e) }
    found
}
```

`golem.read_log(agent, first)` calls the block for every entry from number `first` on, until the block answers `false`. The first entry has number 1. Entries are Golem's own type, `golem.api.oplog.PublicOplogEntry`, so `is` and `match` pick the kinds that matter.

```shell
golem agent invoke 'Ledger("acc-7")' deposit 100
golem agent invoke 'Ledger("acc-7")' deposit 250
golem agent invoke 'Ledger("acc-7")' deposit 50
golem agent invoke 'Auditor("audit")' invocations '"acc-7"'
```

The auditor answers `{ ok: [[9, "deposit"], [13, "deposit"], [17, "deposit"]] }`: the entries where the three invocations finished.

An agent that reads its own log adds entries to it while it reads, so the block has to stop at some point.

## Searching

`golem.search_log(agent, text)` calls the block for every entry that matches a search:

<!-- snippet: docs/snippets/host/src/ledger.blood#search -->
```blood
fn search(state: str, ledger: str, text: str, limit: u64) -> Vec<(u64, str)> fails { Refused } {
    let found: Vec<(u64, str)> = []
    let id = ledger_id(ledger)?
    golem.search_log(id, text) { index, entry =>
        if entry is .Log(line) { found.push((index, line.message.clone())) }
        // `false` stops the search.
        found.len() < limit
    } catch { e => fail log_refused(e) }
    found
}
```

`golem agent invoke 'Auditor("audit")' search '"acc-7"' '"deposited"' 2` answers `{ ok: [[8, "deposited 100 balance=100"], [12, "deposited 250 balance=350"]] }`.

The search language is the one of `golem agent oplog --query`: words that an entry contains, joined with `AND`, `OR` and `NOT`, `"exact phrases"` and `/regular expressions/`. The kind of an entry is a word too, so `log AND broken` finds log lines with `broken`. A field such as `level:error` found nothing in Golem 1.6.5. The command line reads the same log:

```shell
golem agent oplog 'Ledger("acc-7")' --query 'deposited'
golem agent oplog 'Ledger("acc-7")' --from 13
```

## Taking back invocations

`golem.revert_last(agent, n)` takes back the last `n` invocations, and `golem.revert_to(agent, entry)` everything after an entry:

<!-- snippet: docs/snippets/host/src/ledger.blood#revert -->
```blood
fn undo(state: str, ledger: str, n: u64) fails { Refused } {
    let id = ledger_id(ledger)?
    golem.revert_last(id, n) catch { e => fail operation_refused(e) }
}

fn revert(state: str, ledger: str, entry: u64) fails { Refused } {
    let id = ledger_id(ledger)?
    golem.revert_to(id, entry) catch { e => fail operation_refused(e) }
}
```

After `golem agent invoke 'Auditor("audit")' undo '"acc-7"' 1`, the balance is 350 again. On the command line:

```shell
golem agent revert 'Ledger("acc-7")' --number-of-invocations 1
golem agent revert 'Ledger("acc-7")' --last-oplog-index 13
```

A revert takes back the agent's own state. What the reverted invocations did outside, such as an HTTP request or a call to another agent, stays done. The entries stay in the oplog as well, so `read_log` still shows them, and Golem skips them when it replays the agent.

A revert is also the way out for an agent that has failed for good, such as one whose [durable step](../reliability/durability.md#a-step-reports-failures-as-results) failed without a result.

::: warning `golem.revert_last` and plugins
With an oplog processor plugin such as `golem-otlp-exporter`, Golem 1.6.5 refuses `golem.revert_last` from another agent: `Stale count-based revert resolution: expected oplog index 26, found 28`. The plugin writes its own entries after the last invocation. `golem agent revert --number-of-invocations` works in the same case.
:::

## Forks

`golem.fork_agent(source, target, entry)` makes a new agent, `target`, that remembers everything that `source` did up to an entry. `target` has to be a new agent; for one that has run already, the fork fails with `Worker already exists`:

<!-- snippet: docs/snippets/host/src/ledger.blood#fork-at -->
```blood
fn fork_at(state: str, ledger: str, new_ledger: str, entry: u64) fails { Refused } {
    let (from, to) = (ledger_id(ledger)?, ledger_id(new_ledger)?)
    golem.fork_agent(from, to, entry) catch { e => fail operation_refused(e) }
}
```

`golem agent invoke 'Auditor("audit")' fork_at '"acc-7"' '"acc-7-copy"' 14`, then `golem agent invoke 'Ledger("acc-7-copy")' balance` answers 350: the copy has the first two deposits.

An agent can also fork itself with `golem.fork()`. Both copies go on from that point, and each learns which one it is:

<!-- snippet: docs/snippets/host/src/ledger.blood#fork -->
```blood
fn branch(mut state: u64) -> str fails { Refused } {
    let which = golem.fork() catch {
        golem.api.host.AgentOperationError.PermissionDenied => fail Refused { why: "not allowed" },
        golem.api.host.AgentOperationError.BackendError(why) => fail Refused { why: why.clone() },
    }
    // The copy is a phantom of the same agent type and parameters.
    match which {
        .Original(copy) => "original, the copy is ${copy}",
        .Copy(me) => {
            state = 0
            "the copy ${me}, which starts again at 0"
        },
    }
}
```

The caller gets the answer of the original, `"original, the copy is a5ecaa44-3384-52f3-8153-cf4c2dd1437b"`. The copy is a phantom of the same type and parameters, with that id after the parameters:

```shell
golem agent invoke 'Ledger("acc-7")[a5ecaa44-3384-52f3-8153-cf4c2dd1437b]' balance
```

It answers 0, because the copy set its balance to 0.

## Waiting until the log is stored

Golem writes the log as the agent runs, and stores it on its replicas a moment later. `golem.commit(replicas)` waits until everything so far is stored on that many replicas. Call it before the agent tells someone outside about a change, so that a crash of the executor cannot lose what the outside already saw:

<!-- snippet: docs/snippets/host/src/ledger.blood#commit -->
```blood
fn deposit_safely(mut state: u64, cents: u64) -> u64 {
    state = state + cents
    std.Log.info("deposited ${cents}", [.Uint("balance", state)])
    // Waits until the log so far is stored on one replica.
    golem.commit(1)
    state
}
```

`golem agent invoke 'Ledger("acc-9")' deposit_safely 40` answers 40. On the local server the wait is too short to notice. A durable step with `commit: true` does the same for its result; see [Durability](../reliability/durability.md).

## Raw entries

A log processor plugin receives entries as Golem stores them, and `batch.read` turns them into the readable form that `golem.read_log` gives. For raw entries that a processor kept with `batch.take_raw()`, `golem.read_raw_entries(environment, agent, revision, entries) { number, entry => .. }` does the same; `entries` is a list of pairs of an entry's number and the entry. `revision` is the revision of the component that the agent ran when it wrote them. See [Log processors](../plugins/log-processors.md).

## Permissions

The auditor has a card that allows it to read the logs of ledgers, and to revert and fork them. The auditor gets it from `golem.yaml`:

```yaml
agents:
  # The card lets an auditor read the logs of ledgers, and revert and fork them.
  Auditor:
    initialCard:
      lowerBound:
        positive:
          - "env(?agent) @ ?agent : read : GOLEM_AGENT_ID"
          - "oplog(?env/docs:host/Ledger(*)) @ ?agent : read : *"
          - "agent(?env/docs:host/*) @ ?agent : * : *"
        negative: []
      upperBound: {positive: [], negative: []}
```

See [Permission cards](./permission-cards.md) for the language of grants.

---
name: golem-undo-agent-state
description: "Reverts the last calls of a Golem agent with golem agent revert. Use when asked to undo, roll back or take back what an agent did, to restore an agent's state from before a bad call, or to go back to an oplog index."
---

# Undoing calls with `golem agent revert`

```shell
golem agent revert 'Shelf("pantry")' --number-of-invocations 1 --yes
```

This removes the last call from the agent's oplog, so the agent's state is as it was before that call. For example, after `put` raised the count of tea from 2 to 52, the revert brings `find '"tea"'` back to 2.

To go back to a point instead, take an index from `golem agent oplog` (load `golem-debug-agent-history`) and pass it:

```shell
golem agent revert 'Shelf("pantry")' --last-oplog-index 42 --yes
```

`--number-of-invocations` and `--last-oplog-index` exclude each other.

What a revert does not do:

- It does not undo effects outside the agent: an HTTP request that was sent, a row written to a database, a call to another agent. The CLI warns: `External side effects already performed by reverted invocations may not be undone.`
- The reverted entries are gone for good. Without `--yes` the CLI asks first.

For a full reset of one agent, load `golem-delete-agent`.

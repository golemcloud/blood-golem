---
name: golem-delete-agent
description: "Deletes one Golem actor (agent) and all its state with golem actor delete. Use when asked to remove, delete, drop or wipe an actor instance, or to start one actor over from scratch."
---

# Deleting an actor

```shell
golem actor delete 'Shelf("probe")' --yes
```

This removes the actor, its oplog and its files for good. The next call to the same ID creates a fresh actor that runs `new` again. Without `--yes` the CLI asks first, and a non-interactive shell cannot answer.

The ID is the service name with the arguments of `new` (load `golem-invoke-agent-blood` for the syntax). Check the result with `golem actor list Shelf`.

To delete all actors of the application, deploy with `golem deploy --yes --reset`; to recreate them with the same names, `--redeploy-actors` (load `golem-redeploy-agents`). To undo only the last calls, load `golem-undo-agent-state` instead.

Data that the actor wrote outside itself, such as rows in a database or a key-value store, stays.

---
name: golem-delete-agent
description: "Deletes one Golem agent and all its state with golem agent delete. Use when asked to remove, delete, drop or wipe an agent instance, or to start one agent over from scratch."
---

# Deleting an agent

```shell
golem agent delete 'Shelf("probe")' --yes
```

This removes the agent, its oplog and its files for good. The next call to the same ID creates a fresh agent that runs `new` again. Without `--yes` the CLI asks first, and a non-interactive shell cannot answer.

The ID is the service name with the arguments of `new` (load `golem-invoke-agent-blood` for the syntax). Check the result with `golem agent list Shelf`.

To delete all agents of the application, deploy with `golem deploy --yes --reset`; to recreate them with the same names, `--redeploy-agents` (load `golem-redeploy-agents`). To undo only the last calls, load `golem-undo-agent-state` instead.

Data that the agent wrote outside itself, such as rows in a database or a key-value store, stays.

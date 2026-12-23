---
name: golem-redeploy-agents
description: "Deletes and recreates existing Golem agents on the current code with --redeploy-agents, or deletes them with --reset. Use when old agents should start over on new code and their state can be thrown away, when an update is not possible, or when cleaning up during development."
---

# Redeploying or resetting agents

Both throw the state of agents away. Use them only when nobody needs that state; to keep it, load `golem-update-running-agents`.

## `--redeploy-agents`: same names, fresh state

```shell
golem deploy --yes --redeploy-agents
```

For every durable agent of every component in the deployment, Golem deletes the agent (oplog, memory, files) and creates it again with the same ID on the current revision. `new` runs again, so a Blood counter starts at zero. The redeploy also runs when the deployment itself has no changes (`Deployment: no changes required`, then `redeployed all agents`). Agents are handled one after another.

The same without a deployment: `golem redeploy-agents` for the application, `golem component redeploy-agents my-shop:main` for one component.

## `--reset`: no agents at all

```shell
golem deploy --yes --reset
```

Deletes the agents of the deployed components; they are created again only when something calls them. Domains, HTTP and MCP deployments, secrets and plugins stay.

## Which one

- State does not matter, the agents are needed again with the same names: `--redeploy-agents`.
- Clean slate while developing: `--reset`.
- State matters: `--update-agents automatic` or `manual`.

The flags exclude each other. An environment can make one of them the default in `golem.yaml`:

```yaml
environments:
  test:
    server: local
    cli:
      reset: true          # or redeployAgents: true
```

Data that agents wrote outside Golem's agents, such as databases, stays in all cases.

---
name: golem-redeploy-agents
description: "Deletes and recreates existing Golem actors (agents) on the current code with --redeploy-actors, or deletes them with --reset. Use when old actors should start over on new code and their state can be thrown away, when an update is not possible, or when cleaning up during development."
---

# Redeploying or resetting actors

Both throw the state of actors away. Use them only when nobody needs that state; to keep it, load `golem-update-running-agents`.

## `--redeploy-actors`: same names, fresh state

```shell
golem deploy --yes --redeploy-actors
```

For every durable actor of every component in the deployment, Golem deletes the actor (oplog, memory, files) and creates it again with the same ID on the current revision. `new` runs again, so a Blood counter starts at zero. The redeploy also runs when the deployment itself has no changes (`Deployment: no changes required`, then `redeployed all agents`). Actors are handled one after another.

The same without a deployment: `golem redeploy-actors` for the application, `golem component redeploy-actors my-shop:main` for one component.

## `--reset`: no actors at all

```shell
golem deploy --yes --reset
```

Deletes the actors of the deployed components; they are created again only when something calls them. Domains, HTTP and MCP deployments, secrets and plugins stay.

## Which one

- State does not matter, the actors are needed again with the same names: `--redeploy-actors`.
- Clean slate while developing: `--reset`.
- State matters: `--update-actors automatic` or `manual`.

The flags exclude each other. An environment can make one of them the default in `golem.yaml`:

```yaml
environments:
  test:
    server: local
    cli:
      reset: true          # or redeployAgents: true
```

Data that actors wrote outside Golem's actors, such as databases, stays in all cases.

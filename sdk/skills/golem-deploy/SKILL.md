---
name: golem-deploy
description: "Deploys a Blood Golem application with golem deploy, and chooses what happens to existing actors (agents). Use when asked to deploy, ship, push or upload actors to a local Golem server or Golem Cloud, to redeploy after a code change, or when a deployment fails."
---

# Deploying with `golem deploy`

```shell
golem deploy --yes
```

Run it next to `golem.yaml`. It builds what changed (the same as `golem build`), uploads new component revisions, creates the HTTP and MCP deployments of the selected environment, and activates all of it as one deployment revision. Without flags it uses the first environment, `local`, which talks to `http://localhost:9881`. Pass `--yes` (or `-Y`), or the CLI stops at a confirmation prompt.

Actors that exist already keep running on their old component revision. Choose one of these when that matters; they exclude each other:

- `--update-actors automatic` (`-u automatic`): moves actors to the new revision by replaying their history with the new code. Load `golem-update-running-agents`.
- `--update-actors manual`: moves them through a snapshot of their state; the old revision must have `snapshot:` set in `@golem.Actor(..)`.
- `--redeploy-actors`: deletes each actor and creates it again with the same name; its state is lost. Load `golem-redeploy-agents`.
- `--reset` (`-r`): deletes the actors of the deployed components; they start fresh at their next call.

While developing, `golem deploy --yes --reset` gives a clean start. Never pass `--reset` or `--redeploy-actors` against actors whose state someone needs.

## Other flags

- `--plan`: shows the changes without applying them. It still builds, and it can create a missing environment on the server.
- `--force-build`: builds even when sources look unchanged.
- `-E NAME`, `-L`, `-C`: deploy to another environment (`-C` is `cloud`). Load `golem-profiles-and-environments`.
- `--revision N`, `--version V`: roll back. Load `golem-rollback`.
- `-P PRESET`: select a component preset.

## What to check after a deployment

```shell
golem actor-type list                       # the actor types the server knows
golem actor invoke 'Counter("first")' total  # a call
curl http://my-shop.localhost:9006/openapi.yaml
```

An actor type that is missing from `actor-type list` was not served by the component: its `serve` call is missing from `App` in `src/main.blood`. `golem.problems()` does not catch this. Load `golem-troubleshoot-build`.

## Errors

- `Multiple agent types with the same name: X (DUPLICATE_AGENT_TYPE_NAME)`: two services have the name `X`, in one component or in two. Actor type names are unique in an environment.
- `Manifest declares an agent that is not exported by any component`: a name under `agents:` in `golem.yaml` has no service in the code.
- `HTTP_API_MISSING_AGENT_TYPE`: `httpApi` names an actor type that the deployment does not have.
- `undefined value` with `missing: VAR`: a `{{ VAR }}` in `golem.yaml` is not set in the shell.
- `Deployment: no changes required [UP-TO-DATE]`: nothing changed; a new `version:` alone does not make a deployment.

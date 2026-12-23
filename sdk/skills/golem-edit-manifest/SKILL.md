---
name: golem-edit-manifest
description: "Edits golem.yaml, the application manifest of a Blood Golem application: components, actors (agents), environments, HTTP and MCP deployments, presets, includes and the Blood component templates. Use whenever a change touches golem.yaml, when adding a component, actor, environment or deployment, or when the manifest is refused."
---

# Editing `golem.yaml` of a Blood application

The manifest of `golem-blood new` looks like this. Keep `manifestVersion: 1.6.0`, and keep the two component templates exactly as they are: their build step runs `golem-blood`, and their `sources` and `targets` drive the up-to-date checks.

```yaml
manifestVersion: 1.6.0
app: my-shop
includes: ["golem.d/*.yaml"]     # without it, Golem also reads manifests in fetched packages

environments:
  local:
    server: local
  cloud:
    server: cloud

componentTemplates:
  blood: { build: [...], componentWasm: ... }               # actors, functions, middleware
  blood-log-processor: { build: [...], componentWasm: ... }  # a golem.LogProcessor

components:
  my-shop:main:
    dir: .
    templates: blood

agents:
  Counter: {}

httpApi:
  deployments:
    local:
      - subdomain: my-shop        # my-shop.localhost:9006
        agents:
          Counter: {}
```

## Names

- Components are `app:name`. Each has a `dir` with its own `package.blood`; `blood run .golem-blood.blood -- component NAME DIR` makes one (load `golem-add-component`).
- Actors are keyed by the actor type name, which is the Blood service name (`Shelf`), or the `name:` in `@golem.Actor(..)`. A name under `agents:` without a service fails the deployment (`UnknownAgentReference`); a service that is not under `agents:` still deploys.
- Environments are keyed by any name. The first is the default; `-E NAME` selects another.

## What goes where

- `env`, `files`, `plugins`, `config`, `presets`: under `componentTemplates.blood`, `components.NAME` or `agents.NAME`. The more specific level wins. Load `golem-add-env-vars`, `golem-add-initial-files`, `golem-manage-plugins`, `golem-profiles-and-environments`.
- `config`, `secretDefaults` and `initialCard` belong to the settings, secrets and permissions of Blood actors; load the Blood skills for those features.
- `httpApi.deployments.ENV` and `mcp.deployments.ENV`: which actors are reachable on which domain. Load `golem-configure-api-domain` and `golem-configure-mcp-server`.
- `bridge.ts.external` and `bridge.rust.external`: clients for callers outside Golem (`golem-call-from-external-blood`).
- `version`: a label for deployments (`golem-deployment-version`).
- `environments.NAME.cli`: `autoConfirm: true`, `reset: true` or `redeployAgents: true` as defaults for that environment.
- `localServer`: the ports of the local server that subdomains expand to (`golem-local-dev-server`).

## Fragments

Every file in `golem.d/*.yaml` is merged into the manifest. Each needs its own `manifestVersion: 1.6.0`:

```yaml
manifestVersion: 1.6.0
localServer:
  customRequestPort: 46427
  mcpPort: 32955
```

Use fragments for generated or machine-specific parts, such as the ports of a test server.

## Checking an edit

```shell
golem component manifest-trace my-shop:main   # what each layer contributed
golem deploy --yes --plan                     # what a deployment would change
```

Do not invent fields. Golem refuses unknown ones and lists the allowed ones: `agents.Counter: unknown field colour, expected one of templates, config, initialCard, envMergeMode, env, ...`. Do not edit `golem-temp/` or `.blood/`; both are generated.

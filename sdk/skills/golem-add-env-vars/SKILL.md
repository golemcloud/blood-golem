---
name: golem-add-env-vars
description: "Gives Blood agents environment variables through golem.yaml or golem agent new --env, and reads them with std.sys.Env. Use when the user wants to configure an agent with env vars, pass settings or API endpoints into an agent, use {{ VAR }} substitution from the shell, or asks why an env var is missing."
---

# Environment variables for Blood agents

## Reading them

A Blood agent reads them with `std.sys.Env.var`, which returns `Option<str>`. The layer must list `std.sys.Env` in its `needs`, and `golem.Machine` must be provided in `src/main.blood` (the template does that):

<!-- snippet: docs/snippets/cli/src/live.blood#env-and-files -->
```blood
fn district(state: Stock) -> Option<str> { std.sys.Env.var("SHELF_DISTRICT") }

fn rules(state: Stock) -> str fails { Broken } { read_text("/data/rules.txt")? }
```

For typed settings with defaults and secrets, the SDK has `golem.Settings` and `golem.Secret` instead; load `golem-add-config-blood`.

## Setting them in `golem.yaml`

`env` is a map from name to string, at three levels; a more specific level adds to or overrides the one above:

```yaml
componentTemplates:
  blood:
    env:
      TZ: UTC                    # every Blood component of the application
    build: ...                   # keep the template's build as it is

components:
  my-shop:main:
    dir: .
    templates: blood
    env:
      LOG_FORMAT: plain          # every agent of this component

agents:
  Shelf:
    env:
      SHELF_DISTRICT: north      # only this agent type
```

Presets of components and agents can set `env` too (load `golem-profiles-and-environments`). `envMergeMode: replace` on a level drops what the levels above set, and `remove` deletes the listed names.

`golem component manifest-trace my-shop:main` shows which layer set each variable.

## From the shell when deploying

```yaml
agents:
  Shelf:
    env:
      SHELF_DISTRICT: "{{ PANTRY_DISTRICT }}"
```

```shell
PANTRY_DISTRICT=south golem deploy --yes
```

Without the variable, the deployment fails with `undefined value` and `missing: PANTRY_DISTRICT`.

## For one agent

```shell
golem agent new 'Shelf("east")' --env SHELF_DISTRICT=east
```

This creates the agent with the variable. For an agent that exists, it fails with `Worker already exists`. `golem agent list --filter 'env.SHELF_DISTRICT = east'` finds it.

## Gotcha: values are fixed at creation

An agent keeps the variables it was created with. After changing `golem.yaml` and deploying, `Shelf("pantry")` still read `north` while a new `Shelf("fresh-south")` read `south`. Recreate old agents (`golem deploy --yes --redeploy-agents`) when they must see the new value.

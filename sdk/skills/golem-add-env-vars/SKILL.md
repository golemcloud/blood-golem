---
name: golem-add-env-vars
description: "Gives Blood actors (agents) environment variables through golem.yaml or golem actor new --env, and reads them with std.sys.Env. Use when the user wants to configure an actor with env vars, pass settings or API endpoints into an actor, use {{ VAR }} substitution from the shell, or asks why an env var is missing."
---

# Environment variables for Blood actors

## Reading them

A Blood actor reads them with `std.sys.Env.var`, which returns `Option<str>`. The layer must list `std.sys.Env` in its `needs`, and `golem.Machine` must be provided in `src/main.blood` (the template does that):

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
      LOG_FORMAT: plain          # every actor of this component

agents:
  Shelf:
    env:
      SHELF_DISTRICT: north      # only this actor type
```

Presets of components and actors can set `env` too (load `golem-profiles-and-environments`). `envMergeMode: replace` on a level drops what the levels above set, and `remove` deletes the listed names.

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

## For one actor

```shell
golem actor new 'Shelf("east")' --env SHELF_DISTRICT=east
```

This creates the actor with the variable. For an actor that exists, it fails with `Worker already exists`. `golem actor list --filter 'env.SHELF_DISTRICT = east'` finds it.

## Gotcha: values are fixed at creation

An actor keeps the variables it was created with. After changing `golem.yaml` and deploying, `Shelf("pantry")` still read `north` while a new `Shelf("fresh-south")` read `south`. Recreate old actors (`golem deploy --yes --redeploy-actors`) when they must see the new value.

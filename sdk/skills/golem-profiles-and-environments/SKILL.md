---
name: golem-profiles-and-environments
description: "Selects where the golem CLI deploys and talks to: environments in golem.yaml, CLI profiles, and component presets. Use when adding a staging or test environment, deploying to another server, switching between local and cloud, using -E, -L, -C or -P, or when commands reach the wrong server."
---

# Environments, profiles and presets

- An **environment** is a deployment target in `golem.yaml`. Each application has its own agents, components and deployments per environment.
- A **profile** is a CLI setting outside any application: server URL and credentials, in `~/.golem` (or `--config-dir`). It counts only where there is no `golem.yaml`.
- A **preset** is a named set of overrides (`env`, `files`, `plugins`, ...) of a component or agent, chosen per environment or with `-P`.

## Environments

The template has two:

```yaml
environments:
  local:
    server: local        # http://localhost:9881, the server of `golem server run`
  cloud:
    server: cloud        # Golem Cloud
```

The first one is the default. Select another per command:

```shell
golem -E staging deploy --yes
golem -E staging agent invoke 'Counter("s")' add 1
golem -L deploy --yes        # the environment `local`
golem -C deploy --yes        # the environment `cloud`
```

A server of your own:

```yaml
environments:
  staging:
    server:
      url: http://127.0.0.1:9881
      auth:
        staticToken: "{{ STAGING_TOKEN }}"
```

`{{ STAGING_TOKEN }}` comes from the shell when the CLI runs. The first `golem -E staging deploy --yes` creates the environment on that server; `golem environment list` shows each application's environments with their deployment revision and version.

Options per environment:

```yaml
environments:
  test:
    server: local
    cli:
      autoConfirm: true    # as if --yes were given
      reset: true          # every deploy is `deploy --reset`
```

Several sections are keyed by environment name and apply only there: `httpApi.deployments`, `mcp.deployments`, `secretDefaults`, `resourceDefaults`, `retryPolicyDefaults`.

## Profiles

```shell
golem profile list                 # the built-in local and cloud, and your own
golem profile get cloud
golem profile new staging --url https://golem.example.com --static-token "$TOKEN"
golem --profile staging -X environment list
```

`-X` ignores `golem.yaml`, so the profile counts. Without `--static-token`, a new profile signs in with OAuth2 in the browser.

## Presets

```yaml
components:
  my-shop:main:
    dir: .
    templates: blood
    presets:
      standard:
        default: true        # empty, so the overrides below stay opt-in
      verbose:
        env:
          COUNTER_LOG: debug
```

`golem deploy --yes -P verbose` selects `verbose`; otherwise the preset marked `default: true` applies. A single preset without an empty default would apply always. `golem -P verbose component manifest-trace my-shop:main` shows the applied layers, here `blood`, `my-shop:main`, `my-shop:main[verbose]`. `environments.NAME.componentPresets: verbose` selects it for one environment.

---
name: golem-cloud-account-setup
description: "Prepares a Blood Golem application for Golem Cloud: the cloud environment and profile, sign-in, and API tokens. Use when the user wants to deploy to Golem Cloud, log in, create a cloud account or token, or asks what -C does."
---

# Golem Cloud

Golem Cloud is the hosted Golem. A Blood component is a WebAssembly component like any other, so it deploys there the same way as locally; nothing in the Blood code or the build changes.

## The environment

`golem-blood new` writes a `cloud` environment already:

```yaml
environments:
  local:
    server: local
  cloud:
    server: cloud
```

`-C` selects it, for any command:

```shell
golem -C deploy --yes
golem -C actor invoke 'Counter("first")' add 2
golem -C actor list
```

HTTP and MCP deployments are keyed by environment, so the cloud needs its own entry in `golem.yaml`:

```yaml
httpApi:
  deployments:
    cloud:
      - subdomain: my-shop
        agents:
          Counter: {}
```

## The profile and sign-in

The CLI has a built-in profile `cloud` for `https://release.api.golem.cloud/`:

```shell
golem profile list
golem profile get cloud
```

The first command against the cloud opens a sign-in with GitHub in the browser (OAuth2) and keeps the token in the CLI's config folder (`~/.golem`). `golem -C account get` is a harmless first command for that.

## Tokens for CI

```shell
golem -C api-token new        # prints the secret once; store it
golem -C api-token list
```

A CI job then uses a profile with that token, or an environment with a server of its own and `auth: staticToken: "{{ GOLEM_TOKEN }}"` (load `golem-profiles-and-environments`).

## Not tried

The sign-in, `account` and `api-token` commands and a deployment to Golem Cloud were not tried with a Blood application while this skill was written; the commands above exist in the CLI 1.6.5 (`golem account --help`, `golem api-token --help`). Check the result of each step.

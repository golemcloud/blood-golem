---
name: golem-deployment-version
description: "Attaches a version label to Golem deployments with the version field of golem.yaml, from a literal, an env var or Git. Use when asked to version, tag or label deployments, to find which release an environment runs, or when a deployment fails because of its version."
---

# Version labels of deployments

A deployment has a revision, a number the server counts up, and optionally a version, a label you choose. The label shows in the output of `golem deploy`, in `golem environment list` and in the table of `golem deploy --revision 99`, and `golem deploy --version LABEL` rolls back to it (load `golem-rollback`).

The template of `golem-blood new` has no `version:`, so deployments have no label until you add one at the top of `golem.yaml`:

```yaml
manifestVersion: 1.6.0
app: my-shop
version: "0.2.0"
```

The next deployment that changes something prints `Deployment version 0.2.0` and `Deployment Version: 0.2.0`. A new label alone is no change: `golem deploy` then says `Deployment: no changes required`.

## Other sources

`version:` can also read an environment variable when deploying, or be derived from Git:

```yaml
version:
  env: RELEASE           # RELEASE=0.3.0 golem deploy --yes gives 0.3.0
```

```yaml
version:
  git:
    tagPattern: "v*"     # the nearest matching tag: v1.0.0, or v1.0.0-1-gaa32ece one commit later
    hashFallback: true   # the short commit hash, such as d32f978, when no tag matches
    staticFallback: "v0.0.0"   # used outside a Git repository, with a warning
    allowDirty: false    # the default: uncommitted changes fail the deployment
```

With `allowDirty: false`, a changed tracked file fails the deployment with `the git working tree has uncommitted changes and allowDirty is false`. Commit first, or set `allowDirty: true`.

---
name: golem-rollback
description: "Rolls a Golem environment back to an earlier deployment with golem deploy --revision or --version. Use when asked to roll back, revert or go back to a previous deployment or release, or to list the deployments an environment had."
---

# Rolling back a deployment

Every `golem deploy` that changes something creates a deployment revision: the component revisions and HTTP and MCP deployments of the environment at that moment. A rollback makes an earlier one current again. It builds nothing and uploads nothing.

## Find the revision

There is no list command; ask for a revision that does not exist:

```shell
golem deploy --revision 99
```

The CLI prints a table of all deployments, with revision, version and hash, and fails with `Failed to prepare deployment`.

## Roll back

```shell
golem deploy --yes --revision 4
golem deploy --yes --version 0.2.0        # by the label of `version:` in golem.yaml
golem deploy --yes --revision 4 --plan    # only show the difference
```

The CLI prints `Rolled back all changes`, and the rollback itself becomes a new deploy revision. `--version` refuses when two deployments carry the same label; use `--revision` then. `--revision` and `--version` exclude each other, and neither works with `--force-build`.

## Actors

Existing actors keep their component revision. New actors get the revision of the rolled-back deployment; with Golem 1.6.5 a new actor after a rollback to revision 4 ran component revision 3 and lacked the methods added later. Add `--update-actors automatic`, `--redeploy-actors` or `--reset` to change existing actors too (load `golem-update-running-agents`). Moving actors back to older code by automatic update replays their history with the old code and can fail.

## Forward again

A plain `golem deploy --yes` after a rollback deploys the code on disk again; it is a change, so it makes a new revision.

Load `golem-deployment-version` to attach readable labels to deployments.

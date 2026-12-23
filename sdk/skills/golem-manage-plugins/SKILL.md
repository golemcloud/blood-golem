---
name: golem-manage-plugins
description: "Installs Golem plugins on Blood components or actors (agents) through golem.yaml, lists and registers plugins with golem plugin, including the built-in OTLP exporter and plugins written in Blood. Use when asked to add a plugin, export traces or logs with OpenTelemetry, register an oplog processor, or see which plugins exist."
---

# Plugins

A Golem plugin is an oplog processor: a component that receives the oplog entries of the actors it is installed on, in batches. In Blood such a component is a package with a `@derive(golem.LogProcessor)` service, built with the component template `blood-log-processor`. `blood show golem.LogBatch` in such a package shows its API.

## Which plugins exist

```shell
golem plugin list
golem --format json plugin list
```

Golem 1.6.5 has one built-in plugin, `golem-otlp-exporter` version `1.5.9` (source `Builtin`). It sends traces, logs and metrics to an OTLP collector.

## Installing one

Installation is declarative, in `golem.yaml`, on a component template, a component or an actor type:

```yaml
agents:
  Counter:
    plugins:
      - name: golem-otlp-exporter
        version: "1.5.9"
        parameters:
          endpoint: "http://localhost:4318"
          signals: "traces,logs"            # traces (the default), logs, metrics
```

`golem deploy --yes` applies it. It reaches actors created after the deployment; their oplog then starts with the plugin under `initial active plugins` (`golem actor oplog 'Counter("x")'`). Parameter values take `{{ VAR }}` from the shell, as env vars do.

## Registering a plugin written in Blood

Deploy the processor component first, then describe it in a file and register it:

```yaml
# plugin.yaml
name: shop-watcher
version: "1"
description: Reports which methods ran
icon: icon.svg
homepage: none
specs:
  type: OplogProcessor
  componentId: 01a2a3dc-0f49-7a81-a5ef-c7250148d09d     # from golem component get --format json
  componentRevision: 0
```

```shell
golem plugin register plugin.yaml
golem plugin get shop-watcher 1
```

A plugin that is not built in must be granted to each environment that installs it, also the environment of the processor itself. Without the grant, `golem deploy` fails with `Plugin shop-watcher/1 is not available in this environment ... grant the plugin to this environment first`. Golem 1.6.5 has no CLI command for the grant; it is one REST call with the environment id (`environmentId` in `golem --format json component get`) and the plugin id (`id` in `golem --format json plugin get shop-watcher 1`):

```shell
curl -X POST "http://localhost:9881/v1/envs/$ENV_ID/plugins" \
  -H "Authorization: Bearer $TOKEN" -H 'content-type: application/json' \
  -d "{\"pluginRegistrationId\": \"$PLUGIN_ID\"}"
```

On the built-in local server `$TOKEN` is the well-known local token `5c832d93-ff85-4a8f-9803-513950fdfdb1`. Then install the plugin by name and version as above. A new revision of the processor needs a new plugin version: Golem caches plugin settings per version. A processor that traps stops for good and later batches are lost, so test it before installing it widely.

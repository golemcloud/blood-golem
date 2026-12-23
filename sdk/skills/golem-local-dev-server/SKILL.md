---
name: golem-local-dev-server
description: "Runs a local Golem server with golem server run for developing and testing Blood actors (agents), and explains its ports, data folder and flags. Use when asked to start, run, check or configure a local Golem, when deploy says the server is not reachable, or when a second isolated server is needed."
---

# The local Golem server

```shell
golem server run
```

One process with all of Golem. It runs in the foreground and logs to stderr; start it in another terminal or in the background. `golem deploy` and the other commands of the environment `local` talk to it.

Ports by default:

- `9881`: the API that the CLI uses (`--router-port`).
- `9006`: HTTP APIs of the applications, as `<subdomain>.localhost:9006` (`--custom-request-port`).
- `9007`: MCP servers, as `<subdomain>.localhost:9007/mcp` (`--mcp-port`).

`*.localhost` names resolve only on the same machine.

## Before starting one

Check whether a server runs already. Use the one that runs, and do not stop a server that others use:

```shell
golem environment list        # answers when a server is up
```

## Flags

- `--data-dir DIR`: where components, actors and oplogs are kept. Without it, a platform folder of the user.
- `--clean`: deletes the data folder before starting. Everything deployed is gone. Ask before using it on a folder that is not yours.
- `--router-port 0 --custom-request-port 0 --mcp-port 0 --ports-file ports.json`: free ports chosen by the system, written to the file once the server is ready:

  ```json
  { "routerPort": 35101, "customRequestPort": 46427, "mcpPort": 32955 }
  ```

- `--router-addr`, `--config FILE`, `--system-memory-override 2GiB`, `--actor-filesystem-root DIR`: for special setups.
- `-X` (global): ignore the `localServer` section of a `golem.yaml` in the current folder.

When the server listens on other ports, set `localServer` in `golem.yaml` (or a fragment in `golem.d/`), so that subdomains expand to the right port; and point the CLI to the API with `GOLEM_BUILTIN_LOCAL_URL=http://127.0.0.1:PORT`. Load `golem-integration-test-setup` for the whole recipe.

## Logs

The server is ready after the line `Golem server is ready, router_port: ..., custom_request_port: ..., mcp_port: ...`.

## Stopping and wiping

Ctrl-C (SIGINT) stops it. `golem server clean` deletes its data folder; it asks first. Never run it, or `--clean`, on a data folder that other people or actors use.

---
name: golem-integration-test-setup
description: "Sets up tests of Blood actors (agents) against a real, isolated Golem server: a test environment, a server on free ports with its own data folder, and calls through the CLI and HTTP. Use when writing integration or end-to-end tests, CI jobs, or anything that must deploy and call actors without touching the developer's local server."
---

# Integration tests against an isolated Golem

`blood test` checks the logic of actors without Golem. Crash recovery, updates, HTTP routes and calls between actors need a server (see also `golem-test-crash-recovery`). For those, run a server of the test's own, so that tests neither see nor change the developer's actors.

## 1. A test environment

```yaml
environments:
  local:
    server: local
  test:
    server: local
    cli:
      autoConfirm: true    # no prompts
      reset: true          # every deploy starts without actors

httpApi:
  deployments:
    test:
      - subdomain: my-shop-test
        agents:
          Counter: {}
```

## 2. A server on free ports

```sh
#!/bin/sh
set -eu
run=$(mktemp -d)
golem -X server run --data-dir "$run/data" --clean -Y \
  --router-port 0 --custom-request-port 0 --mcp-port 0 \
  --ports-file "$run/ports.json" > "$run/server.log" 2>&1 &
server=$!
trap 'kill -INT $server; wait $server || true; rm -rf "$run" golem.d/test-ports.yaml' EXIT

# The ports file appears once the server is ready.
i=0
until [ -f "$run/ports.json" ]; do
  i=$((i + 1)); [ $i -lt 60 ] || { cat "$run/server.log"; exit 1; }
  sleep 1
done
port() { sed -n "s/.*\"$1\": *\([0-9]*\).*/\1/p" "$run/ports.json"; }
```

`--data-dir` and `--clean` act on the new temporary folder only. `-X` keeps the server from reading `localServer` of the application.

## 3. Point the CLI and the subdomains at it

```sh
export GOLEM_BUILTIN_LOCAL_URL="http://127.0.0.1:$(port routerPort)"
mkdir -p golem.d
printf 'manifestVersion: 1.6.0\nlocalServer:\n  customRequestPort: %s\n  mcpPort: %s\n' \
  "$(port customRequestPort)" "$(port mcpPort)" > golem.d/test-ports.yaml
```

The template's `golem.yaml` includes `golem.d/*.yaml` already. Without the fragment, subdomains expand to port 9006 and the test's HTTP calls miss the server. Run parallel test jobs in separate copies of the application, because the fragment is shared.

## 4. Deploy and call

```sh
golem -E test deploy
golem -E test actor invoke -n 'Counter("t")' add 3          # { ok: 3 }
curl -s -X POST "http://my-shop-test.localhost:$(port customRequestPort)/counters/t/add" \
  -H 'content-type: application/json' -d '{"by": "4"}'      # "7"
```

Use `golem --format json ...` and read `resultJson` to check results (load `golem-cli-structured-output`). In HTTP bodies, `u64` and `i64` are JSON strings (`"4"`); smaller numbers are JSON numbers.

## Gotchas

- Never run `golem server clean` or `--clean` without `--data-dir` in a test: that wipes the developer's own server.
- Wait for the ports file, not a fixed time.
- `cli.reset: true` deletes the actors at each deploy, but a deploy with no changes still prints `Deployment: no changes required` and then `deleted all agents`.
- Stop the server with SIGINT and wait for it before deleting its folder.

---
name: golem-call-from-external-blood
description: "Calls Blood actors (agents) from programs outside Golem: through TypeScript or Rust clients that Golem generates, or through plain HTTP. Use when a web app, CLI, server, script or test written in another language must call a Blood actor, or when asked for a client SDK, bridge or REST access to actors."
---

# Calling Blood actors from outside Golem

Golem generates no Blood client: a program outside Golem uses a generated TypeScript or Rust client, or HTTP. Both work for Blood actors, because they rely on the actor types that the component describes, not on its language.

## Generated TypeScript or Rust clients

Ask for them in `golem.yaml`; `golem build` then writes one client package per actor type:

```yaml
bridge:
  ts:
    external:
      agents: [Counter]          # or "*"; actor type or component names
      outputDir: ./bridge/ts
  rust:
    external:
      agents: [Counter]
      outputDir: ./bridge/rust
```

Put `outputDir` outside `src`. `golem build` rewrites the client folders when it regenerates them (after a change of the actors, or with `--force-build`), which also removes their `node_modules` and compiled files; do not edit them, and repeat the steps below after each such build.

### TypeScript

```shell
cd bridge/ts/counter-client && npm install && npm run build
```

The caller depends on it (`"counter-client": "file:../my-shop/bridge/ts/counter-client"`) and calls:

```typescript
import { Counter, configure } from 'counter-client';

configure({ server: { type: 'local' }, application: 'my-shop', environment: 'local' });

const counter = await Counter.get('from-typescript');
console.log(await counter.add(5n));      // { ok: 5n }
console.log(await counter.add(5000n));   // { err: { limit: 1000n } }
console.log(await counter.total());      // 5n
```

`u64` is `bigint`; `fails { E }` gives `{ ok }` or `{ err }`; enum cases are `{ tag: 'Dry' }` and `{ tag: 'Frozen', val: {...} }`. For a server of your own, `server: { type: 'custom', url, token }`; for the cloud, `{ type: 'cloud', token }`.

### Rust

```toml
[dependencies]
counter-client = { path = "../my-shop/bridge/rust/counter-client" }
tokio = { version = "1", features = ["macros", "rt-multi-thread"] }
```

```rust
use counter_client::{configure, Counter, GolemServer};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    configure(GolemServer::Local, "my-shop", "local");
    let counter = Counter::get("from-rust".to_string()).await?;
    println!("{:?}", counter.add(5).await?);   // Ok(5)
    println!("{}", counter.total().await?);    // 5
    Ok(())
}
```

Golem 1.6.5 and 1.6.6 write `golem-client` and `golem-common` with `branch = "main"` into the client's `Cargo.toml`, and that branch no longer fits: the build fails with 39 errors such as `cannot find type AgentId in module golem_client::model`. Pin both to the server's release after every `golem build`:

```shell
sed -i 's/branch = "main"/tag = "v1.6.6"/' bridge/rust/counter-client/Cargo.toml
```

A `[patch]` section in the caller does not help: Cargo refuses a patch to the same Git source.

## Plain HTTP

Actors with `@golem.Actor(mount: ..)` and route attributes answer HTTP once `golem.yaml` lists them under `httpApi` (load `golem-configure-api-domain`):

```shell
curl -X POST http://my-shop.localhost:9006/counters/web/add \
  -H 'content-type: application/json' -d '{"by": "2"}'     # "2"
curl http://my-shop.localhost:9006/counters/web/total       # "2"
```

`u64` values are JSON strings; a failure answers 500 with its value (`{"limit":"1000"}`). `/openapi.yaml` describes every route, so OpenAPI generators can make a client in any language.

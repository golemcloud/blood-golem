# Compatibility

This page lists the versions that the SDK is built and tested with, the features of Golem that it covers, and the limits that are known. Each feature in the table ran live on a local Golem 1.6.5, with crashes of the server where that matters.

## Versions

| What | Version | Notes |
| --- | --- | --- |
| Blood | 0.0.19 | `blood --version` |
| Golem | 1.6.6 | Server and CLI. The live tests run on this version. 1.6.5 has the same WIT interfaces, but differs in details of retries and quotas. `blood run .golem-blood.blood -- doctor` says `wrong` for a Golem that is not a 1.6. |
| Clang and `wasm-ld` | Clang 19 or later | For the C part of the bindings, and for the LLVM code that Blood writes. Clang 18 stops with `error: expected type`. |
| Binaryen | 134 | Downloaded by the build, or `WASM_OPT`, with `wasm-merge` in the same folder. |
| wasm-tools | 1.248.0 | Downloaded by the build, or `WASM_TOOLS`. |
| Golem's WIT | `golem:agent` 2.0.0, `golem:api` 1.5.0, `golem:durability` 1.6.0, `golem:tool` 0.1.0, `golem:rdbms` 1.5.0, `wasi:http` 0.3.0 | The interfaces that a component imports and exports. |

The machines that `golem-blood` knows how to download tools for are Linux on x86-64 and AArch64, and macOS on x86-64 and Apple silicon. On others, set `WASM_OPT` and `WASM_TOOLS`.

## Features of Golem

| Feature | In the SDK | Where |
| --- | --- | --- |
| Actor types, constructors, methods, documentation and prompts | Yes | [Defining actors](../actors/define.md) |
| Values: records, variants, flags, tuples, fixed lists, unions, multimodal input, text and binary with languages and MIME types, paths, URLs, quantities with units | Yes | [Values](../actors/values.md) |
| Refined types as limits of the input | Yes | [Values](../actors/values.md) |
| State, snapshots (default, every N calls, every interval, custom), updates of running actors | Yes | [State and updates](../actors/state-and-updates.md) |
| Configuration and secrets | Yes | [Configuration](../actors/configuration.md) |
| Ephemeral actors and phantom actors | Yes | [Instances](../actors/instances.md) |
| Calls between actors: typed clients, calls in parallel, cancelling a pending call, call metadata | Yes | [Calling actors](../actors/calling.md) |
| Scheduled calls and triggers | Yes | [Scheduling](../actors/scheduling.md) |
| Reflection: list actor types, describe them, call with JSON, JSON Schema | Yes | [Reflection](../actors/reflection.md) |
| Durable steps, retry policies, and the oplog | Yes | [Durability](../reliability/durability.md), [Retries](../reliability/retries.md) |
| Sagas with compensation | Yes | [Sagas](../reliability/sagas.md) |
| Promises that people complete | Yes | [Waiting for people](../reliability/waiting-for-people.md) |
| HTTP endpoints, path and query parameters, raw bodies, auth, CORS, read-only caching | Yes | [Endpoints](../web/endpoints.md) |
| HTTP routers with raw requests, static files and OpenAPI | Yes | [Routers](../web/routers.md) |
| Webhooks | Yes | [Webhooks](../web/webhooks.md) |
| Outgoing HTTP, with streaming of request and response | Yes, also as Blood's `http.Client` | [HTTP client](../web/http-client.md) |
| WebSockets | Yes | [WebSockets](../web/websockets.md) |
| Streams as parameters and results of methods | Yes | [Actor streams](../streams/actor-streams.md) |
| Durable streams, with outside readers and writers | Yes | [Durable streams](../streams/durable-streams.md) |
| Functions, calls of functions, middleware | Yes | [Functions](../functions/define.md) |
| Postgres, MySQL and Ignite, also through Blood's `sql` package | Yes | [Databases](../data/databases.md) |
| Files, initial files | Yes, also as Blood's `std.sys.Fs` | [Files](../host/files.md) |
| Key-value store and blob store | Yes | [Storage](../host/storage.md) |
| Logging and tracing, also through Blood's `std.Log` | Yes | [Logging and tracing](../host/logging-and-tracing.md) |
| Quotas | Yes | [Quotas](../host/quotas.md) |
| Permission cards | Yes | [Permission cards](../host/permission-cards.md) |
| Reading and searching the oplog of an actor | Yes | [History](../host/history.md) |
| Log processor plugins | Yes | [Log processors](../plugins/log-processors.md) |
| Unit tests without a server | Yes | [Testing](../start/testing.md) |
| Embedded databases: SQLite, Turso | No | Blood's own SQLite does not compile to WebAssembly, and Turso is a Rust library. Use Postgres, or the state of the actor. |
| Golem's AI libraries (`golem-ai`) | No | Call the [API of the provider](../web/llm.md) over HTTP. |
| Generated clients for programs outside of Golem | No | Golem generates them for TypeScript and Rust, and they can call actors in Blood. |
| WASI sockets (`std.sys.Net`, `Dns`, `Poll`) | No | Golem refuses them unless its operator turns them on. Use the database layers, the HTTP client and WebSockets. |

## Known limits

### Golem runs one call of an actor at a time

Golem 1.6 runs the invocations of one actor strictly one after another. While a method waits, every other call to the same actor waits in the queue; only the cached answer of a `@golem.read_only` method comes back at once. Inside one invocation, a method can wait for several things at once. Golem 2.0 is going to overlap invocations, which is why a waiting method reaches its state only through `cx.with_state`.

- Golem 1.6 never cancels a running invocation, and it has not enabled the asynchronous cancel built-ins of the component model.
- A call cannot outlive the invocation that started it. Do not keep a running call in the state of an actor.
- A method has 30 seconds of work after its answer, or after the end of its last stream. Then Golem interrupts it and starts it again. Use `trigger` for longer work.

### Answers are not checked against their own limits

Golem checks the parameters of a method against their limits, but the SDK does not check the answer. When an answer breaks a limit, Golem refuses it, and the actor takes no more calls until it is reverted. `fail` before you return such a value.

### Streams

These are bugs of Golem, found with 1.6.5. Their code is the same in 1.6.6, except for the replay of a call of a Golem function through middleware, which we have not tried again. The SDK works around them where it can:

- Passing on a stream after reading from it fails inside Golem. The SDK stops the actor with the trap `blood_stream_passed_on_after_reading_from_it` instead.
- Golem does not record whether a write into a stream was accepted, so the SDK records it. A write next to other waits needs `golem.first_of` instead of `Io.any`.
- Reading or writing a stream inside `golem.durable` breaks replay, so the SDK refuses it.
- A call of a Golem function with streams that runs through middleware, and is interrupted while it streams, never finishes after the restart. No workaround is known.
- About 32 writes succeed before the first one waits for the reader.
- Streams cannot be parameters of a constructor, of `at` or of `trigger`.

### Databases

- Postgres arrays that hold a NULL, and `jsonpath` values, cannot be read. Postgres refuses composites with a NULL inside. Empty arrays are refused.
- Golem reports `timetz` offsets with the wrong sign and pads numerics with zeros. The SDK corrects both.
- Ignite dates move by a day when the Ignite server does not run in UTC.
- MySQL and Ignite savepoints, and every isolation level, cannot be used.
- Golem keeps the outcome of an Ignite transaction only in memory, so a crash during a commit can never be resolved.
- A statement that was running when the server crashed can run again.

### Log processors

- A trap in `process` stops the processor for good, and later entries are lost.
- Golem ignores an error that a processor returns, and does not send the entries again.
- Effects of a processor can happen twice.
- Golem caches the settings of a plugin for each plugin version.
- Entries from before an update are decoded with the new revision.
- The Golem CLI refuses to deploy a component that only exports `oplog-processor`, so the SDK also exports an empty interface for Golem functions.

### Other

- Golem always nests a new span in the one that is open, so the `parent` that `std.Log.span_at` takes has no effect.
- Golem's JSON writes a `u64` as a string, such as `"42"`.
- With Golem 1.6.5, after several hard kills of the server in a row and with a rate quota used up, `reserve` waited 49 seconds for Golem to renew the quota instead of refusing. Without a crash it refuses in 0.1 seconds.

---
name: golem-durable-streams-blood
description: Serves the streams of a Blood Golem endpoint over the Durable Streams HTTP protocol, with `@golem.put_` and `@golem.streams(..)`, and reads or writes durable streams at any URL from an actor (agent) with `golem.DurableReader` and `golem.DurableWriter`. Use when a browser or another service should write to or read from an actor's stream over HTTP, resume a stream from an offset, follow it with long-poll or server-sent events, or when an actor consumes or produces a stream at a URL.
---

# Durable Streams

Durable Streams is an HTTP protocol for streams that clients can read again from any offset and write without gaps or repeats. An endpoint whose method takes or returns `golem.Stream` speaks it: each call gets a URL, and each stream of the call a URL below it.

<!-- snippet: docs/snippets/web/src/pipes.blood#translator -->
```blood
/// Its streams have URLs: clients write words to `inbox` and read them back from `outbox`.
@derive(golem.Actor)
@golem.Actor(mount: "/translators/{name}")
pub service Translator {
    fn new(name: str) -> u64

    /// PUT .../shout/invocations/<call> starts a call. Then
    /// .../shout/invocations/<call>/streams/inbox takes words, and .../outbox returns them.
    @golem.put_(path: "/shout")
    @golem.streams(names: "inbox=words, outbox=result", max_readers: 4)
    fn shout(mut cx: golem.Cx<u64>, move words: golem.Stream<str>, mut answer: golem.Answer<golem.Stream<str>>)
        fails { golem.Cancelled }

    /// Everything that the call needs is in the URL, so a client only reads.
    @golem.put_(path: "/ticks/{count}")
    fn ticks(mut cx: golem.Cx<u64>, count: u32, mut answer: golem.Answer<golem.Stream<u32>>) fails { golem.Cancelled }

    /// Bytes go through as they are, as `image/png` at both URLs.
    @golem.put_(path: "/pictures")
    @golem.streams(types: "image/png=data, image/png=result")
    fn pictures(state: u64, move data: golem.Stream<u8>) -> golem.Stream<u8>
}
```

## The URLs of an endpoint

A method with streams is always called with `PUT`, whatever verb the attribute names; use `@golem.put_`. For the endpoint `<base>` = `/translators/{name}/shout`:

- `PUT <base>` starts a call with a new name, and answers 201 with `Location: <base>/invocations/<id>`. `PUT <base>/invocations/<call>` starts the call with the name `<call>`.
- `POST <base>/invocations/<call>/streams/<stream>` appends to an input. A JSON array is several items; to append one array, wrap it in another. `Stream-Closed: true` closes the stream, with or without items. It answers 204 with `Stream-Next-Offset`.
- `GET .../streams/<stream>?offset=-1` reads from the start. Go on with the `Stream-Next-Offset` of the answer; offsets are opaque texts. `live=long-poll` waits for new items, `live=sse` sends server-sent events. `Stream-Closed: true` in an answer that is up to date is the end.
- A stream is known by its parameter name, `$result` for a result that is a stream, or a field of a result that has only streams. `names: "inbox=words, outbox=result"` renames them in URLs.

```shell
B=http://docs-web.localhost:9006/translators/t1/shout
curl -X PUT $B/invocations/one
curl -H 'Content-Type: application/json' -H 'Stream-Closed: true' -d '["good","morning"]' $B/invocations/one/streams/inbox
curl "$B/invocations/one/streams/outbox?offset=-1"       # ["GOOD","MORNING"]
curl "$B/invocations/one/streams/outbox?offset=-1&live=sse"
```

Other settings of `@golem.streams`: `types: "image/png=data"` for streams of `u8`, `write: false` (clients cannot write), `delete: false` and `delete_call: false`, `max_readers` (up to 16) and `max_writes` (requests per second).

Gotchas:

- A call goes on until its streams have ended, and Golem starts no other call of the same actor meanwhile. Give each client an actor of its own, or use a phantom.
- Parameters that are no streams come from the path and query: `/ticks/{count}`. Golem adds 16 routes for each such endpoint; one that clashes with another endpoint does not compile.
- The items of a served stream cannot hold streams, secrets, quotas or cards.

## Read and write durable streams from an actor

<!-- snippet: docs/snippets/web/src/pipes.blood#archive -->
```blood
/// Reads and writes durable streams at any URL that speaks the protocol.
@derive(golem.Actor)
pub service Archive {
    fn new(name: str) -> Vec<str>

    /// Appends the lines to the stream at `url`, and ends it.
    fn publish(mut cx: golem.Cx<Vec<str>>, url: str, lines: Vec<str>) -> u64 fails { golem.Cancelled, FetchFailed }

    /// Reads the stream at `url` to its end, and keeps what it read. With `events` it
    /// waits for new items with server-sent events instead of long polls.
    fn collect(mut cx: golem.Cx<Vec<str>>, url: str, events: bool) -> Vec<str> fails { golem.Cancelled, FetchFailed }

    /// Turns a durable stream of bytes into a stream of this actor.
    fn bytes(mut cx: golem.Cx<Vec<str>>, url: str, mut answer: golem.Answer<golem.Stream<u8>>)
        fails { golem.Cancelled, FetchFailed }
}

fn stream_failed(e: golem.DurableError) -> FetchFailed { FetchFailed { why: "${std.text.show(e.problem)}: ${e.message}" } }

pub layer Archive.Live: Archive needs { golem.Api } {
    fn new(name: str) -> Vec<str> { [] }

    fn publish(mut cx: golem.Cx<Vec<str>>, url: str, lines: Vec<str>) -> u64 fails { golem.Cancelled, FetchFailed } {
        let out = golem.DurableWriter.json(url, golem.DurableWriteOptions {})
        defer golem.DurableWriter.close(move out)
        try {
            // Golem records each confirmed append. After a restart the open one is sent
            // again with the same producer and number, and the server stores it once.
            let _ = out.append_all(mut cx.io, lines)?
            let _ = out.finish(mut cx.io)?
        } catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            golem.BadValue { reason } => fail FetchFailed { why: reason.clone() },
            // An append that timed out stays open: the server may have it all the same.
            e => fail FetchFailed {
                why: if out.is_open() && e.problem is .TimedOut | .Transport {
                    "${stream_failed(e).why}; the lines may have arrived"
                } else {
                    stream_failed(e).why
                },
            },
        }
        lines.len()
    }

    fn collect(mut cx: golem.Cx<Vec<str>>, url: str, events: bool) -> Vec<str> fails { golem.Cancelled, FetchFailed } {
        let options = golem.DurableReadOptions { live: if events { .Events } else { .LongPoll } }
        let input = golem.DurableReader.json(url, options)
        defer golem.DurableReader.close(move input)

        let out: Vec<str> = []
        try {
            // `.None` only at the end of the stream: until then this waits for more.
            while input.next_as<str>(mut cx.io)? is .Some(line) { out.push(line) }
        } catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            golem.BadValue { reason } => fail FetchFailed { why: reason.clone() },
            e => fail stream_failed(e),
        }
        cx.with_state { mut kept => for line in out { kept.push(line.clone()) } }
        out
    }

    fn bytes(mut cx: golem.Cx<Vec<str>>, url: str, mut answer: golem.Answer<golem.Stream<u8>>)
        fails { golem.Cancelled, FetchFailed }
    {
        let input = golem.DurableReader.bytes(url, golem.DurableReadOptions {})
        defer golem.DurableReader.close(move input)
        let out = answer.open(mut cx.io)?
        errdefer golem.StreamWriter.abort(move out)

        // After the answer a failure reaches nobody, so it stops the actor.
        let _ = input.forward_bytes(mut cx.io, mut out) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            e => fail stream_failed(e),
        }
        golem.StreamWriter.finish(move out)
    }
}
```

- `DurableReader.json` reads JSON values (`next`, or `next_as<T>` in Golem's JSON form, which the streams of actors have); `DurableReader.bytes` reads bytes with `next_bytes`. `next` waits until somebody writes or closes the stream.
- `DurableWriter.append`, `append_all<T>` and `append_bytes` send one append each; `finish` closes the stream for everybody, `close` only lets go of the writer.
- Golem records every request, so an actor that recovers goes on where it was. A request in flight during the crash is sent again; an append keeps its producer and number, so the server stores it once. Never put these calls into a `golem.durable` step.
- Short failures are repeated (`DurableRetry`: 8 times, from 100 ms doubling up to 30 s). Then a `golem.DurableError` with a `problem` arrives. A failed append stays open: `retry` sends it again before anything else can be appended. `is_open()` tells whether one is open.
- A writer counts its appends from zero under its `producer` name. A new writer that reuses a name needs a higher `epoch`, or the server takes its appends for repeats and drops them without an error.
- One append carries at most 1 MiB and 4096 values on Golem.
- `place()` gives the place to go on from later (`DurableReadOptions { from_: place }`).
- `DurableReadOptions { live: .Events }` reads with server-sent events instead of long polls (`.LongPoll`, the default).
- `reader.forward(..)` passes JSON items on to a `golem.StreamWriter` of the actor; `forward_bytes(..)` does it for bytes (`Archive.bytes`).
- `json_as` and `bytes_as` take a `golem.SecretHandle<str>` (`secret.handle()`) and send it as `Authorization: Bearer ..`; the actor never sees the token.

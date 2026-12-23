# Durable Streams

Durable Streams is an HTTP protocol for streams that can be read again from any place, and written without gaps or repeats. The streams of an endpoint speak it, so browsers and services read and write them over plain HTTP, and actors read and write such streams at any URL.

## Streams with URLs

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

A client starts a call, writes words into `inbox`, and reads `outbox`:

```shell
$ B=http://docs-web.localhost:9006/translators/t1/shout
$ curl -X PUT $B/invocations/one
$ curl -H 'Content-Type: application/json' -H 'Stream-Closed: true' \
    -d '["good","morning"]' $B/invocations/one/streams/inbox
$ curl "$B/invocations/one/streams/outbox?offset=-1"
["GOOD","MORNING"]
```

## Every call has a URL, and every stream one below it

A method that takes or returns streams is an endpoint like any other, with `@golem.put_(path: ..)`. It is always called with `PUT`, whatever verb its attribute names. For the path `<base>` of the endpoint, Golem serves:

| Request | What it does |
|---|---|
| `PUT <base>` | starts a call with a new name: 201 with `Location: <base>/invocations/<id>` |
| `PUT <base>/invocations/<call>` | starts the call named `<call>`: 201 |
| `POST .../invocations/<call>/streams/<stream>` | appends to an input stream: 204, or 200 with the producer headers below |
| `GET .../invocations/<call>/streams/<stream>?offset=-1` | reads a stream from its start |
| `DELETE` on a call or a stream | gives it up |

The names of all calls of an actor share one space. Parameters that are no streams come from the path and the query, as `count` in `/ticks/{count}`, since nothing else can carry them.

## A stream is known by its parameter

A stream parameter is called by its name, a result that is a stream is `$result`, and each field of a result that has only streams is its own stream. `names: "inbox=words, outbox=result"` gives them other names in URLs; on the right stands a parameter, a field of the result, or `result`.

```shell
$ curl -X PUT http://docs-web.localhost:9006/translators/t1/ticks/5/invocations/run
$ curl 'http://docs-web.localhost:9006/translators/t1/ticks/5/invocations/run/streams/$result?offset=-1&live=long-poll'
[1]
```

## Writing: a POST is a batch

The body of a `POST` to a JSON stream is one item, or an array of items. To append one item that is an array, wrap it in another array. `Stream-Closed: true` ends the stream, together with the items of the body or with an empty body. A stream of `u8` takes raw bytes, of the type that `types: "image/png=data"` sets.

`Producer-Id`, `Producer-Epoch` and `Producer-Seq` together make a `POST` safe to repeat. The server takes the first one (200), answers a repeat with 204, and keeps its items only once. Count `Producer-Seq` up from 0 with each new `POST`.

## Reading: offsets, long-poll and server-sent events

A `GET` returns what is there from `offset`, and the place after it in `Stream-Next-Offset`. Offsets are texts that only the server understands; `-1` is the start. The next request takes the offset of the previous answer.

- `live=long-poll` waits for new items, up to 30 seconds, and answers 204 when nothing came. Ask again with the offset and the `Stream-Cursor` of that answer as `cursor`.
- `live=sse` answers with server-sent events: `event: data` with the items, and `event: control` with the next offset and whether the stream is closed.
- `Stream-Closed: true` in an answer that is up to date (`Stream-Up-To-Date: true`) is the end of the stream.

```shell
$ curl "$B/invocations/one/streams/outbox?offset=-1&live=sse"
event: data
data: ["GOOD","MORNING"]

event: control
data: {"streamClosed":true,"streamNextOffset":"0100...","upToDate":true}
```

## The settings of @golem.streams

- `names`: the names of the streams in URLs.
- `types`: the media types of streams of bytes, `"image/png=data, image/png=result"`. Text and JSON are not allowed there. Such a stream is a `golem.Stream<u8>`, and its bytes go through as they are, as `pictures` shows.
- `write: false`: clients cannot write to the input streams; only actors can.
- `delete: false`: clients cannot give up a stream. `delete_call: false`: nor the whole call.
- `max_readers`: how many readers can wait at one stream, up to 16.
- `max_writes`: how many `POST`s a second one stream takes.

## One call at a time holds the actor

A call goes on until its streams have ended, and until then Golem starts no other call of the same actor. Give each client an actor of its own, for example one `Translator` for each user, or use a phantom actor.

The items of a served stream cannot hold streams, secrets, quotas or permission cards, and each endpoint with streams adds 16 routes below its path. A route that clashes with another endpoint does not compile.

## Actors read and write durable streams too

`golem.DurableReader` and `golem.DurableWriter` use the same protocol from inside an actor, at any URL that speaks it: the streams of other actors, or of another service.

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

```shell
$ curl -X PUT http://docs-web.localhost:9006/translators/t1/shout/invocations/two
$ golem actor invoke 'Archive("a")' publish \
    '"http://docs-web.localhost:9006/translators/t1/shout/invocations/two/streams/inbox"' '["one", "two"]'
{ ok: 2 }
$ golem actor invoke 'Archive("b")' collect \
    '"http://docs-web.localhost:9006/translators/t1/shout/invocations/two/streams/outbox"'
{ ok: ["ONE", "TWO"] }
```

## Golem records every request

An actor that recovers from a crash goes on reading and writing where it was: what the server had confirmed is taken from the log. A request that was in flight during the crash is sent again; an append keeps its producer and number then, so the server stores it only once. So do not put these calls into a `golem.durable` step.

- `DurableReader.json(url, options)` reads JSON values: `next` returns a `std.json.Value`, and `next_as<T>` a `T` in Golem's JSON form, which the streams of actors have. `DurableReader.bytes` reads bytes with `next_bytes`; they do not come in the parts in which they were written.
- `next` waits until somebody writes or closes the stream, and returns `.None` only at its end.
- `golem.DurableReadOptions { live: .Events }` waits for new items with server-sent events, one request for many items; the default, `.LongPoll`, asks again for each batch. `collect` above takes either.
- `reader.place()` is the place to go on from later, with `golem.DurableReadOptions { from_: place }`. After a batch that was read in part, it is the place before that batch.
- `reader.forward(mut cx.io, mut writer)` sends the rest into a stream of the actor, for a method that returns a durable stream as a `golem.Stream`.
- `reader.forward_bytes(mut cx.io, mut writer)` does the same for a reader of bytes and a `golem.StreamWriter<u8>`, as `bytes` above does.
- `DurableWriter.json(url, options)` and `DurableWriter.bytes(url, type, options)` write; `append`, `append_all<T>` and `append_bytes` send one append each. `finish` ends the stream for everybody, and `close` only lets go of the writer.

## Failures are repeated, and an open append waits

Requests that failed for a moment are sent again, by `DurableRetry`: up to 8 times, after 100 ms first and then twice as long each time, up to 30 s. Then a `golem.DurableError` reports the last failure, with a `problem` such as `NotFound`, `Gone`, `TooLarge` or `Fenced`.

An append that failed stays open, because the server may have it all the same. `writer.retry(mut cx.io)` sends it again, and the server takes it only once; nothing else can be appended before that. `writer.is_open()` tells whether one is open, so that `publish` above can say that its lines may have arrived. Golem takes at most 1 MiB and 4096 values in one append.

::: warning
A writer counts its appends from zero, under its `producer` name. A new writer that uses a name again needs a higher `epoch`; otherwise the server takes its appends for repeated ones, and they are lost without an error.
:::

`json_as` and `bytes_as` take a `golem.SecretHandle<str>`, from `secret.handle()`, and send it as `Authorization: Bearer ..` without the actor seeing the token. A reader waits at most `timeout` for one request, 60 seconds unless set; this has to be longer than the 30 seconds that Golem holds a request with nothing new.

---
name: golem-make-http-request-blood
description: Sends HTTP requests from a Blood Golem actor (agent) to other servers, either with the SDK's `golem.HttpRequest` or with Blood's own `http.Client` through the package `golem.http` (`blood run .golem-blood.blood -- add http`), which lets third-party Blood libraries run unchanged. Covers GET and POST with JSON, headers and tokens, status codes, timeouts, several requests at once, reading large bodies in parts, streamed uploads, deadlines, repeated requests after a crash, and errors. Use when an actor calls a REST API, fetches a page, posts JSON, or uses a Blood library that needs `http.Client`.
---

# HTTP requests from an actor

There are two clients. Pick by who writes the code that sends:

- `golem.HttpRequest`, in the SDK: for code you write in the actor. It waits through `golem.Io`, so it works next to timers, streams and other requests, and `golem.Cancelled` can interrupt it.
- `http.Client`, Blood's own interface, through `golem.http.Live`: for libraries that ask for `http.Client` and know nothing of Golem, such as Blood's `otel`. It has no `golem.Io`, so it blocks the actor while it waits: nothing else in the actor goes on, and the request cannot be cancelled or waited for together with something else.

## golem.HttpRequest

Build the request, `send(mut cx.io)`, and close the answer: an `HttpResponse` is linear and holds the connection until `golem.HttpResponse.close`.

<!-- snippet: docs/snippets/web/src/prices.blood#get -->
```blood
fn item(mut cx: golem.Cx<u32>, url: str) -> Item fails { golem.Cancelled, FetchFailed } {
    try {
        let answer = golem.HttpRequest.get(url)
            .header("Accept", "application/json")
            .within(std.time.Duration { ns: 10_000_000_000 })
            .send(mut cx.io)?
        // The body stays open until it is closed.
        defer golem.HttpResponse.close(move answer)

        // A status such as 404 is an answer, not a failure.
        if !answer.is_ok() { fail FetchFailed { why: "the shop answered ${answer.status}" } }
        answer.read_json<Item>(mut cx.io)?
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        FetchFailed { why } => fail FetchFailed { why: why.clone() },
        golem.BadValue { reason } => fail FetchFailed { why: reason.clone() },
        e => fail fetch_failed(e),
    }
}
```

- A status such as 404 or 500 is an answer, not a failure. Check `answer.status` or `answer.is_ok()`.
- `golem.HttpError` is a request without an answer: `BadUrl`, `BadRequest`, `TimedOut(phase)`, `NoConnection`, `Untrusted` (TLS), `BadResponse`, `Denied` (the actor may not reach the server) and `Failed`. `read_json` also fails with `golem.BadValue`.
- `.within(time)` gives up when the server shows no sign for that long; the field `limits` (`HttpLimits`) sets the connection, the head of the answer and the gap between parts one by one.
- `.json(value)` encodes with `std.Json` and sets `Content-Type`; `.text`, `.bytes` and `.header` do the rest. `read`, `read_text` and `read_json<T>` read the whole body; `next` reads it part by part (`size` below).
- Golem adds the headers `traceparent` and `idempotency-key` to the requests. An answered request is never sent again; one that was in flight during a crash is sent again after the restart, with the same `idempotency-key`. A server that takes payments or changes data must recognize the key (docs: reliability/durability.md).
- Keep tokens out of the code: read them from a `golem.Secret` right before the request (golem-add-llm-blood shows how). The oplog still keeps every request with all headers, `Authorization` too, and `golem actor oplog` and oplog processors see it. Tell the user, and prefer short-lived tokens.

<!-- snippet: docs/snippets/web/src/prices.blood#post -->
```blood
fn report(mut cx: golem.Cx<u32>, url: str, token: str, item: Item) -> str fails { golem.Cancelled, FetchFailed } {
    try {
        let answer = golem.HttpRequest.post(url)
            .header("Authorization", "Bearer ${token}")
            .json(item)
            .send(mut cx.io)?
        defer golem.HttpResponse.close(move answer)
        answer.read_text(mut cx.io)?
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
}
```

Several requests at once: `start()` sends one without waiting, and `HttpCall.wait` takes its answer.

<!-- snippet: docs/snippets/web/src/prices.blood#parallel -->
```blood
fn statuses(mut cx: golem.Cx<u32>, urls: Vec<str>) -> Vec<u16> fails { golem.Cancelled, FetchFailed } {
    try {
        // All requests are on their way before the first answer is awaited.
        let calls = Vec.new_linear<golem.HttpCall>()
        defer Vec.drain_with(move calls) { move c => golem.HttpCall.close(move c) }
        for url in urls { calls.push_linear(golem.HttpRequest.get(url).start()?) }

        let out: Vec<u16> = []
        for i in 0..calls.len() {
            let answer = calls[i].wait(mut cx.io)?
            out.push(answer.status)
            golem.HttpResponse.close(move answer)
        }
        out
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
}
```

<!-- snippet: docs/snippets/web/src/prices.blood#parts -->
```blood
fn size(mut cx: golem.Cx<u32>, url: str) -> u64 fails { golem.Cancelled, FetchFailed } {
    try {
        let answer = golem.HttpRequest.get(url).send(mut cx.io)?
        defer golem.HttpResponse.close(move answer)

        let total = 0u64
        while answer.next(mut cx.io)? is .Some(part) { total = total + part.len() }
        total
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
}
```

`answer.op()` is ready when the next part has arrived, so `cx.io.any([answer.op(), timer.op()])` stops reading when a `golem.Timer` runs out:

<!-- snippet: docs/snippets/web/src/prices.blood#deadline -->
```blood
fn size_within(mut cx: golem.Cx<u32>, url: str, ms: u64) -> u64 fails { golem.Cancelled, FetchFailed } {
    try {
        let answer = golem.HttpRequest.get(url).send(mut cx.io)?
        defer golem.HttpResponse.close(move answer)
        let timer = golem.Timer.after(std.time.Duration { ns: ms.to_i64() * 1_000_000 })
        defer golem.Timer.close(move timer)

        // Counts what arrives until the body ends or the time is up.
        let total = 0u64
        loop {
            if cx.io.any([answer.op(), timer.op()])? == 1 { break }
            match answer.next(mut cx.io)? { .Some(part) => total = total + part.len(), .None => break }
        }
        total
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
}
```

A body that is written while it goes out: `.upload()` returns a `golem.HttpUpload`; `write` returns `false` when the server wants no more, `golem.HttpUpload.finish` waits for the answer, and `golem.HttpUpload.close` gives up.

<!-- snippet: docs/snippets/web/src/prices.blood#upload -->
```blood
fn upload(mut cx: golem.Cx<u32>, url: str, lines: Vec<str>) -> str fails { golem.Cancelled, FetchFailed } {
    // The body goes out while it is written: nothing waits for all of it.
    let upload = golem.HttpRequest.post(url).header("Content-Type", "text/plain").upload() catch {
        e => fail fetch_failed(e)
    }
    try {
        for line in lines {
            // `false`: the server wants no more, and may have answered already.
            if !upload.write(mut cx.io, std.bytes.of_str("${line}\n"))? { break }
        }
    } catch {
        golem.Cancelled {} => {
            golem.HttpUpload.close(move upload)
            fail golem.Cancelled {}
        },
    }

    // Ends the body and waits for the answer.
    let answer = golem.HttpUpload.finish(move upload, mut cx.io) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
    defer golem.HttpResponse.close(move answer)
    answer.read_text(mut cx.io) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => fail fetch_failed(e),
    }
}
```

## Blood's http.Client through golem.http

Add the package next to `package.blood`:

```shell
blood run .golem-blood.blood -- add http
```

It adds `golem.http`, Blood's `http`, and the grants that Blood asks for. Then provide the layer in `dispatch` in `main.blood`, after `golem.Machine`:

<!-- snippet: docs/snippets/web/src/main.blood#dispatch -->
```blood
/// Golem enters the component here. `golem.http.Live` gives Blood's `http.Client` to
/// the actors that need it, here to `Headlines`.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide {
            golem.Machine,
            // The test server speaks plain HTTP. Without this, only https:// works.
            golem.http.Live(golem.http.Config { allow_http: true }),
            Actors,
            App,
        } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

`golem.http.Config {}` allows only `https://`; a request to `http://` fails with "http is not allowed" until `allow_http: true`. Actors and libraries then `needs { http.Client }`:

<!-- snippet: docs/snippets/web/src/headlines.blood#library -->
```blood
/// Could come from any Blood library: it knows `http.Client`, and nothing of Golem.
fn first_line(url: str) -> str needs { http.Client } fails { http.ClientError } {
    let page = http.Client.get(url)?
    let text = std.text.from_utf8_lossy(page.body)
    text.split("\n")[0].clone()
}
```

<!-- snippet: docs/snippets/web/src/headlines.blood#agent -->
```blood
/// Reads the first lines of news pages.
@derive(golem.Actor)
pub service Headlines {
    fn new(name: str) -> u32

    fn headline(mut read: u32, url: str) -> str fails { FetchFailed }

    /// Several pages, at most `at_once` at the same time.
    fn statuses(read: u32, urls: Vec<str>, at_once: u64) -> Vec<str>
}

/// `http.Client` comes from `golem.http.Live`, which `main.blood` provides.
pub layer Headlines.Live: Headlines needs { http.Client } {
    fn new(name: str) -> u32 { 0 }

    fn headline(mut read: u32, url: str) -> str fails { FetchFailed } {
        read = read + 1
        first_line(url) catch { e => fail FetchFailed { why: std.text.show(e) } }
    }

    fn statuses(read: u32, urls: Vec<str>, at_once: u64) -> Vec<str> {
        let requests = [http.ClientRequest.get(url) for url in urls]
        [
            match r { .Ok(page) => "${page.status}", .Err(e) => std.text.show(e) }
            for r in http.Client.execute_all(requests, at_once)
        ]
    }
}
```

`http.Client.execute_all` sends a batch with a limit of requests at a time, and Blood's layers for retries, redirects and cookies work on top. The failures are `http.ClientError`, not `golem.HttpError`.

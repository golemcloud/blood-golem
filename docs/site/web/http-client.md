# Calling other servers

An actor sends HTTP requests to other servers with `golem.HttpRequest`, and Golem records each answer in the actor's log. Libraries written for Blood's own `http.Client` run in an actor too, through the package `golem.http`.

## Get an item as JSON

<!-- snippet: docs/snippets/web/src/prices.blood#types -->
```blood
/// An item of a shop, as its server sends it: `{"name": "lamp", "price": 30}`.
@derive(std.Json, golem.Schema, Eq, Show)
pub struct Item {
    pub name: str,
    pub price: u32,
}

/// A request that did not give the expected answer.
@derive(golem.Schema, Eq, Show)
pub struct FetchFailed { pub why: str }

/// Says what went wrong, in words for the caller.
fn fetch_failed(e: golem.HttpError) -> FetchFailed {
    FetchFailed {
        why: match e {
            .BadUrl(url) => "not a URL: ${url}",
            .TimedOut(phase) => "no answer in time: ${phase}",
            .NoConnection(why) | .Untrusted(why) | .BadResponse(why) | .BadRequest(why) | .Failed(why) => why.clone(),
            .Denied => "this actor may not reach the server",
        },
    }
}
```

<!-- snippet: docs/snippets/web/src/prices.blood#service -->
```blood
/// Watches the prices of a shop.
@derive(golem.Actor)
pub service PriceCheck {
    fn new(shop: str) -> u32

    /// GETs an item as JSON.
    fn item(mut cx: golem.Cx<u32>, url: str) -> Item fails { golem.Cancelled, FetchFailed }

    /// POSTs an item as JSON with a token, and returns the answer as text.
    fn report(mut cx: golem.Cx<u32>, url: str, token: str, item: Item) -> str fails { golem.Cancelled, FetchFailed }

    /// Asks several servers at once, and returns their statuses.
    fn statuses(mut cx: golem.Cx<u32>, urls: Vec<str>) -> Vec<u16> fails { golem.Cancelled, FetchFailed }

    /// Reads a large answer part by part, and returns its size.
    fn size(mut cx: golem.Cx<u32>, url: str) -> u64 fails { golem.Cancelled, FetchFailed }

    /// Sends the lines as one body, bit by bit, and returns the answer as text.
    fn upload(mut cx: golem.Cx<u32>, url: str, lines: Vec<str>) -> str fails { golem.Cancelled, FetchFailed }

    /// Counts the bytes of the body that arrive within `ms` milliseconds after its head.
    fn size_within(mut cx: golem.Cx<u32>, url: str, ms: u64) -> u64 fails { golem.Cancelled, FetchFailed }
}
```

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

With a test server on port 18080 that sends `{"name":"lamp","price":30}` at `/item`:

```shell
$ golem actor invoke 'PriceCheck("shop")' item '"http://127.0.0.1:18080/item"'
{ ok: { name: "lamp", price: 30 } }
$ golem actor invoke 'PriceCheck("shop")' item '"http://127.0.0.1:18080/nothing"'
{ error: { why: "the shop answered 404" } }
$ golem actor invoke 'PriceCheck("shop")' item '"http://127.0.0.1:1/item"'
{ error: { why: "the server refused the connection" } }
```

## Two clients for two kinds of code

| | `golem.HttpRequest` | `http.Client` through `golem.http` |
|---|---|---|
| For | code that you write for Golem | Blood libraries that know nothing of Golem |
| Waits | through `golem.Io`, next to timers, streams and other requests | blocking the whole actor |
| Can be cancelled | yes, with `golem.Cancelled` | no |
| Package | the SDK | `blood run .golem-blood.blood -- add http` |

Use `golem.HttpRequest` unless a library asks for `http.Client`.

## A request is built step by step

`golem.HttpRequest.get`, `.post`, `.put`, `.patch` and `.delete` start a request, and `.new(method, url)` takes any method. Then:

- `.header(name, value)` adds a header; a name can occur twice. `.header_bytes` takes a value that is not UTF-8.
- `.json(value)` encodes the value with `std.Json` and sets `Content-Type: application/json`. `.text(str)` and `.bytes(data)` set other bodies.
- `.within(time)` gives up when the server shows no sign for that long. The field `limits` sets the times for the connection, for the head of the answer, and between two parts of the body, one by one.
- `.send(mut cx.io)` sends it and waits for the head of the answer.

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

Golem adds `traceparent` and `idempotency-key` headers of its own. A request that has been answered is never sent again: after a crash, Golem takes its answer from the log. A request that was in flight during the crash has no answer in the log, so Golem sends it again, with the same `idempotency-key`. A server that changes something, such as taking a payment, should recognize the key and do it once. See [durability](../reliability/durability.md).

::: warning
The log keeps each request with all its headers, `Authorization` too. `golem actor oplog` shows the token in plain text, and so does every oplog processor that the environment sends the log to. Prefer tokens that expire soon or that you can revoke.
:::

## A body that is written while it goes out

`.upload()` sends the head at once and returns a `golem.HttpUpload`, which takes the body part by part with `write`. `write` returns `false` when the server wants no more. `golem.HttpUpload.finish` ends the body and waits for the answer, and `golem.HttpUpload.close` gives up:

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

## An answer has to be closed

`golem.HttpResponse` is linear: it holds the connection until `golem.HttpResponse.close(move answer)`, which `defer` does at the end of the block. It has `status`, `headers`, `is_ok()` for 200 to 299, and `header(name)` in any case. The body can be read once:

- `read`, `read_text` and `read_json<T>` read all of it. `read_json` fails with `golem.BadValue` when the JSON does not fit `T`.
- `next` returns the next part, or `.None` at the end. That keeps a large body out of memory:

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

`answer.op()` is ready when the next part has arrived, so `cx.io.any` can wait for it and for a timer together. This method counts what a server sends within a given time, and stops when the time is up:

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

With 2000 ms it counts all 1000000 bytes of a fast server. A server that sends 6 bytes and pauses for 5 seconds before the other 6 gives 6 after 2 seconds, and 12 with 8000 ms.

## A status is no failure

A server that answers 404 or 500 has answered: `send` returns the answer, and the actor decides. `golem.HttpError` means that there is no answer:

| Case | Meaning |
|---|---|
| `BadUrl(url)` | not an `http` or `https` URL |
| `BadRequest(why)` | a header, the method or the body is not what HTTP allows |
| `TimedOut(phase)` | a limit ran out: `Connection`, `Answer` or `Part` |
| `NoConnection(why)` | no such server, or it refused the connection |
| `Untrusted(why)` | TLS failed |
| `BadResponse(why)` | the answer broke off or was not HTTP |
| `Denied` | the actor may not talk to this server |
| `Failed(why)` | Golem could not carry out the request |

## Several requests at once

`start()` sends a request and returns a `golem.HttpCall` without waiting. `wait` takes the answer later:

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

Three requests to a server that takes three seconds for each answer come back after about four seconds together, not nine. `HttpCall.op()` can go into `cx.io.any([..])` with other things to wait for.

## Blood's http.Client in an actor

The package `golem.http` puts Blood's `http.Client` on top of Golem's requests, so that a Blood library that asks for `http.Client` runs in an actor without a change. Add it next to `package.blood` of the component:

```shell
blood run .golem-blood.blood -- add http
```

This adds the packages `golem.http` and `http`, and the grants that `http` asks for in `package.blood`. Provide `golem.http.Live` in `main.blood`, after `golem.Machine`:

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

`golem.http.Config {}` allows only `https://`. A request to `http://` then fails with "http is not allowed", until `allow_http: true`.

A library function needs nothing but `http.Client`, and an actor needs it in the `needs` of its layer:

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

```shell
$ golem actor invoke 'Headlines("news")' statuses '["http://127.0.0.1:18080/item", "http://127.0.0.1:18080/missing", "http://127.0.0.1:1/"]' 2
["200", "404", "GET http://127.0.0.1:1/: connect: the server refused the connection"]
```

::: warning
`http.Client` has no `golem.Io`. While it waits for a server, it blocks the actor: nothing else in it goes on, and the request cannot be cancelled. Use `golem.HttpRequest` in code of your own.
:::

Its failures are `http.ClientError`, and Blood's layers for retries, redirects and cookies work on top of it as anywhere else.

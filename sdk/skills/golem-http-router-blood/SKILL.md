---
name: golem-http-router-blood
description: Builds an HTTP router in a Blood Golem component with `@derive(golem.Router)`, which gets each request whole as a `golem.WebRequest` and answers with a `golem.WebResponse`, and serves static files of the component. Use when the user wants a web site, HTML pages, static assets, raw requests and responses, custom status codes or headers, streaming response bodies, an OpenAPI document of their own, or routes that endpoints of actors (agents) cannot express.
---

# HTTP routers

A router is a service like an actor, with `@derive(golem.Router)`. Golem first tries the `files`, in order, and gives every other request below `mount` to the handler. A router has no parameters, gets a fresh instance for every request, and only HTTP can reach it. It can call actors through their clients.

<!-- snippet: docs/snippets/web/src/bakery.blood#bakery -->
```blood
/// The web site of a bakery under `/bakery`. Files come first: `/bakery/` is the page,
/// `/bakery/assets/..` are its files, and `handle` gets every other request.
@derive(golem.Router)
@golem.Router(
    mount: "/bakery",
    files: "/=/web/index.html, /assets/*=/web/assets",
    file_headers: "X-Frame-Options: DENY",
)
pub service Bakery {
    /// A router has no parameters. Its state is fresh for every request.
    fn new() -> ()

    fn handle(mut cx: golem.Cx<()>, move request: golem.WebRequest) -> golem.WebResponse fails { golem.Cancelled }

    /// An OpenAPI document for `GET /bakery/openapi.json`.
    fn openapi(state: ()) -> str
}
```

<!-- snippet: docs/snippets/web/src/bakery.blood#handle -->
```blood
pub layer Bakery.Live: Bakery needs { golem.Api } {
    fn new() -> () { () }

    fn handle(mut cx: golem.Cx<()>, move request: golem.WebRequest) -> golem.WebResponse fails { golem.Cancelled } {
        let (head, body) = golem.WebRequest.split(move request)

        // An order is the only request with a body.
        if head.method == "POST" && head.path == "/bakery/orders" {
            let (status, text) = try {
                let bytes = golem.read_body(move body, mut cx.io, 1000)?
                (201u16, "ordered: ${std.text.from_utf8_lossy(bytes)}")
            } catch {
                golem.Cancelled {} => fail golem.Cancelled {},
                golem.BodyTooLarge { limit } => (413u16, "an order has at most ${limit} bytes"),
                golem.BadValue { reason } => (400u16, reason),
            }
            return golem.WebResponse.text(mut cx.io, status, text)?
        }
        golem.Stream.close(move body)

        if head.path == "/bakery/hours" {
            return golem.WebResponse.json(mut cx.io, 200, ["Mo-Fr 7-18", "Sa 8-12"].to_vec())?
        }
        let (status, text) = page(head)
        golem.WebResponse.text(mut cx.io, status, text)?
    }

    fn openapi(state: ()) -> str {
        "{\"openapi\":\"3.1.0\",\"info\":{\"title\":\"Bakery\",\"version\":\"1\"},\"paths\":{\"/hours\":{\"get\":{\"responses\":{\"200\":{\"description\":\"Opening hours\"}}}}}}"
    }
}
```

## What differs from an actor

- `mount` has no parameters, and `new` takes nothing but `golem.Settings<..>`.
- The handler is one method of any name that takes `move request: golem.WebRequest` and returns a `golem.WebResponse`, or answers through `mut answer: golem.Answer<golem.WebResponse>`. It cannot fail except with `golem.Cancelled`: answer with a status such as 500 instead.
- `head.path` is the whole path with the mount, still with its `%` escapes. `head.query` is the text after `?`, or `.None`. `head.header(name)` ignores case.
- The body is a `golem.Stream<Vec<u8>>` that you must use exactly once: `golem.read_body(move body, mut cx.io, limit)` reads it up to a limit (else `golem.BodyTooLarge`), or `golem.Stream.close(move body)` drops it.
- `golem.WebResponse.text`, `.json` and `.new` make a response with a body that is ready; `.streaming` passes on a stream that exists already, such as the body of the request.
- `openapi(state) -> str` returns a JSON OpenAPI document, whose paths Golem merges into `/openapi.json` at the root of the domain, next to those of the actors.

## Static files

`files` maps public paths below the mount to files of the component. `/=/web/index.html` serves `/bakery` and `/bakery/`, and `/assets/*=/web/assets` the files in that directory. A missing file goes on to the next entry and at last to the handler, which answered 404 for `/bakery/assets/nope.css` above. Golem sets `Content-Type` from the file name; `file_headers` adds headers, one per line, but not those that Golem sets itself.

The files must be in the component: list them for the router in golem.yaml, with `targetPath` as `files` names it.

<!-- snippet: docs/snippets/web/golem.yaml#files -->
```yaml
agents:
  Bakery:
    files:
      - sourcePath: ./files/web/index.html
        targetPath: /web/index.html
        permissions: read-only
      - sourcePath: ./files/web/assets/style.css
        targetPath: /web/assets/style.css
        permissions: read-only
```

The router goes under `httpApi` like an actor (golem-add-http-endpoint-blood).

## Answers that stream

With a `golem.Answer`, `answer.respond(mut cx.io, status, headers)` sends the status and headers at once and returns a writer for the body. Here the body of the request comes back in capitals as it arrives:

<!-- snippet: docs/snippets/web/src/bakery.blood#stream -->
```blood
/// Sends the body back in capitals while it still arrives. A router that answers
/// through a `golem.Answer` can write the body after the status and headers.
@derive(golem.Router)
@golem.Router(mount: "/echo")
pub service Shouter {
    fn new() -> ()

    fn handle(
        mut cx: golem.Cx<()>,
        move request: golem.WebRequest,
        mut answer: golem.Answer<golem.WebResponse>,
    ) fails { golem.Cancelled }
}

pub layer Shouter.Live: Shouter needs { golem.Api } {
    fn new() -> () { () }

    fn handle(
        mut cx: golem.Cx<()>,
        move request: golem.WebRequest,
        mut answer: golem.Answer<golem.WebResponse>,
    ) fails { golem.Cancelled } {
        let (head, body) = golem.WebRequest.split(move request)
        let input = golem.Stream.open(move body, mut cx.io)?
        defer golem.Reader.close(move input)

        let out = answer.respond(mut cx.io, 200, [golem.WebHeader.new("Content-Type", "text/plain")].to_vec())?
        errdefer golem.StreamWriter.abort(move out)
        loop {
            let part = input.next(mut cx.io) catch { golem.Cancelled {} => fail golem.Cancelled {}, _ => break }
            let .Some(bytes) = part else { break }
            let loud = [if b >= 'a' && b <= 'z' { b - 32 } else { b } for b in bytes]
            if !out.write(mut cx.io, move loud)? { break }
        }
        golem.StreamWriter.finish(move out)
    }
}
```

Write large bodies in parts of about 64 KiB: Golem refuses parts near 3 MiB. `golem.StreamWriter.abort` in an `errdefer` makes a failure after the head visible instead of a body that looks complete; it stops the actor.

The HTTP gateway limits a whole exchange, queueing and streaming included, to 5 minutes (`exchange_timeout`): before the response it answers 504, after it the stream is cut off. A streamed upload to `/echo` stopped after about 300 seconds. Do not stream for longer; hand long work to an actor and let the client ask again.

## Tests

Put the logic that needs only the head into a plain function, and test it with a `golem.WebHead` built as a struct. `head.with_body(move body)` makes a `golem.WebRequest` for a handler that reads the body.

<!-- snippet: docs/snippets/web/src/web_tests.blood#router-test -->
```blood
test "the bakery greets by name, and knows no other pages" {
    let head = golem.WebHead {
        method: "GET", scheme: "http", authority: "docs-web.localhost:9006",
        path: "/bakery/hello", query: .None,
        headers: [golem.WebHeader.new("X-Name", "Ada")].to_vec(),
    }
    assert page(head) == (200u16, "Hello, Ada")
    assert page(golem.WebHead { path: "/bakery/cake", headers: [], ..head }).0 == 404
}
```

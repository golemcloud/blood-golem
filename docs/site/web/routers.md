# Routers and static files

A router gets each HTTP request whole, with its method, path, headers and body, and answers with a status, headers and a body of its own. It also serves files of the component, such as the pages and assets of a web site.

## The web site of a bakery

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

The files come into the component through `golem.yaml`, and the router goes under `httpApi` like an agent:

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

```shell
$ curl http://docs-web.localhost:9006/bakery/
<!doctype html>
<title>Bakery</title>
...
$ curl -H 'X-Name: Ada' http://docs-web.localhost:9006/bakery/hello
Hello, Ada
$ curl -d '2 loaves' http://docs-web.localhost:9006/bakery/orders
ordered: 2 loaves
$ curl http://docs-web.localhost:9006/bakery/hours
["Mo-Fr 7-18","Sa 8-12"]
```

## A router is an agent with fewer powers

To Golem a router is an agent type of a special kind:

- Its `mount` has no parameters, and `new` takes nothing but `golem.Settings<..>`.
- Each request gets a fresh router, so its state lives for one request.
- Only HTTP reaches it; no agent and no command line can call it. It can call agents through their clients.
- It has at most one handler: a method of any name that takes `move request: golem.WebRequest` and returns a `golem.WebResponse`, or answers through a `golem.Answer<golem.WebResponse>`.
- The handler cannot fail, except with `golem.Cancelled`. It answers with a status such as 500 instead.
- `@golem.Router(..)` takes `auth` and `cors` as an agent does ([authentication and CORS](./auth-and-cors.md)). With `auth: true` the handler can take a `golem.agent.common.Principal`.

## Files come first

`files` lists pairs `public=file`, separated by commas. The public path is below the mount, and a public path that ends in `/*` stands for a whole directory. For a request, Golem tries the pairs in their order, then the next pair when the file is missing, and gives the request to the handler last:

- `/=/web/index.html` answers `/bakery` and `/bakery/`.
- `/assets/*=/web/assets` answers `/bakery/assets/style.css` with `/web/assets/style.css`.
- `/bakery/assets/nope.css` is no file, so the handler answers it, here with 404.

Golem sets `Content-Type` from the name of the file, such as `text/html` and `text/css`, and adds `X-Content-Type-Options: nosniff`. `file_headers` adds headers of your own, one on each line; those that Golem sets itself are refused while the router compiles.

The files must be in the component: each one needs an entry under `files` of the router in `golem.yaml`, whose `targetPath` is the file that `files` names.

## The request arrives while it is sent

`golem.WebRequest.split` takes the body out of the request. The rest is a `golem.WebHead` that can be kept and copied:

- `method`, `scheme` and `authority`, the host with its port.
- `path`, the whole path with the mount, such as `/bakery/hours`, with its `%` escapes still in it.
- `query`, the text after `?`, or `.None`. An empty query is not the same as none.
- `headers`, a list of `golem.WebHeader` whose values are bytes, and `header(name)`, the first one as text, in any case.

The body is a `golem.Stream<Vec<u8>>`, and it is linear, so the handler uses it exactly once. `golem.read_body(move body, mut cx.io, limit)` reads it whole, and fails with `golem.BodyTooLarge` beyond `limit`. `golem.Stream.close(move body)` drops it.

## Three ways to answer

- `golem.WebResponse.text(mut cx.io, status, text)` and `.json(mut cx.io, status, value)` set `Content-Type` and the body. `.new(mut cx.io, status, headers, bytes)` takes any headers, also several with the same name.
- `golem.WebResponse.streaming(status, headers, move body)` passes on a stream that exists already, such as the body of the request.
- `answer.respond(mut cx.io, status, headers)` sends the status and headers at once and returns a writer for the body, for a handler with a `golem.Answer`.

Golem answers 502 instead of a response it cannot send: a status outside 200 to 599, a header name or value that HTTP does not allow, or `content-length` twice.

## A body can be written while it is read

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

```shell
$ curl -d 'hello bakery' http://docs-web.localhost:9006/echo
HELLO BAKERY
```

Write a large body in parts of about 64 KiB: Golem refuses parts that come near 3 MiB. `golem.StreamWriter.abort` in an `errdefer` stops the agent when something fails after the status was sent, so that a cut body never looks complete.

Golem gives a whole exchange 5 minutes, from the start of the request to the end of the response, with the time the request waits in the queue. A request that has no response by then gets 504, and a streamed response that is still going is cut off: an upload to `/echo` that kept sending stopped after about 300 seconds. The limit is `exchange_timeout` in the configuration of the HTTP gateway. Keep long work out of the exchange, for example in an agent that the client asks again later.

## A router can be tested without Golem

A handler that needs only the head can be a plain function, and a test builds a `golem.WebHead` as a struct:

<!-- snippet: docs/snippets/web/src/bakery.blood#page -->
```blood
/// The answer to the other requests. It needs nothing but the head, so a test can
/// check it without Golem.
fn page(head: golem.WebHead) -> (u16, str) {
    match head.path {
        "/bakery/hello" => (200, "Hello, ${head.header("X-Name") ?? "stranger"}"),
        _ => (404, "no ${head.path} here"),
    }
}
```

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

`head.with_body(move body)` makes a whole `golem.WebRequest` of a head and a `golem.Stream<Vec<u8>>`, for a test of a handler that reads the body.

## The OpenAPI document of a router

`openapi(state) -> str` returns an OpenAPI 3.1 document in JSON, whose paths start at the mount. Golem merges them into `/openapi.json` at the root of the domain, next to the endpoints of the agents. In the example, `/bakery/hours` appears there.

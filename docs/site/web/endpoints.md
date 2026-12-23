# HTTP endpoints

An actor with a mount path answers HTTP requests: each method with a verb attribute becomes an endpoint, and Golem turns the request into a call and the result into a response. Browsers, `curl` and other services can then use the actor without a Golem client.

## A task board over HTTP

Two types for the values that travel:

<!-- snippet: docs/snippets/web/src/board.blood#types -->
```blood
/// One task on a board.
@derive(golem.Schema, Eq, Show)
pub struct Task {
    pub id: u32,
    pub title: str,
    pub done: bool,
}

/// There is no task with this number.
@derive(golem.Schema, Eq, Show)
pub struct NoTask { pub id: u32 }
```

The actor says where it lives and which methods are endpoints:

<!-- snippet: docs/snippets/web/src/board.blood#board -->
```blood
/// A list of tasks. Each board name is an actor of its own.
@derive(golem.Actor)
@golem.Actor(mount: "/boards/{name}")
pub service Board {
    /// `{name}` in the mount path is this parameter.
    fn new(name: str) -> Vec<Task>

    /// GET /boards/<name>/tasks
    @golem.get(path: "/tasks")
    fn list(tasks: Vec<Task>) -> Vec<Task>

    /// POST /boards/<name>/tasks with the body {"title": "..."}
    @golem.post(path: "/tasks")
    fn add(mut tasks: Vec<Task>, title: str) -> Task

    /// 404 when there is no such task.
    @golem.get(path: "/tasks/{id}")
    fn find(tasks: Vec<Task>, id: u32) -> Option<Task>

    /// 500 with the failure as JSON when there is no such task.
    @golem.post(path: "/tasks/{id}/done")
    fn finish(mut tasks: Vec<Task>, id: u32) -> Task fails { NoTask }

    /// 204, since nothing comes back.
    @golem.delete(path: "/tasks/{id}")
    fn remove(mut tasks: Vec<Task>, id: u32)
}
```

How it works is no different from an actor without HTTP:

<!-- snippet: docs/snippets/web/src/board.blood#live -->
```blood
pub layer Board.Live: Board {
    fn new(name: str) -> Vec<Task> { [] }

    fn list(tasks: Vec<Task>) -> Vec<Task> { tasks.clone() }

    fn add(mut tasks: Vec<Task>, title: str) -> Task {
        let last = if tasks.is_empty() { 0u32 } else { tasks[tasks.len() - 1].id }
        let task = Task { id: last + 1, title: title.clone(), done: false }
        tasks.push(task.clone())
        task
    }

    fn find(tasks: Vec<Task>, id: u32) -> Option<Task> {
        for t in tasks { if t.id == id { return .Some(t.clone()) } }
        .None
    }

    fn finish(mut tasks: Vec<Task>, id: u32) -> Task fails { NoTask } {
        for t in mut tasks {
            if t.id == id {
                t.done = true
                return t.clone()
            }
        }
        fail NoTask { id }
    }

    fn remove(mut tasks: Vec<Task>, id: u32) {
        tasks = [t.clone() for t in tasks if t.id != id]
    }
}
```

The actor goes into `golem.yaml` twice: under `agents`, and under `httpApi` for the domain that serves it.

<!-- snippet: docs/snippets/web/golem.yaml#deployment -->
```yaml
httpApi:
  deployments:
    local:
      - subdomain: docs-web  # docs-web.localhost:9006
        agents:
          Board: {}
          Preview: {}
          Desk: {}
          Library: {}
          Press: {}
          Checkout: {}
          Translator: {}
          Bakery: {}
          Shouter: {}
          Notebook:
            # Stands in for a real sign-in while developing.
            testSessionHeaderName: X-Test-Auth
```

After `golem deploy --yes` the board answers on the local server:

```shell
$ curl -H 'Content-Type: application/json' -d '{"title":"buy milk"}' http://docs-web.localhost:9006/boards/home/tasks
{"done":false,"id":1,"title":"buy milk"}
$ curl http://docs-web.localhost:9006/boards/home/tasks/1
{"done":false,"id":1,"title":"buy milk"}
$ curl -X POST http://docs-web.localhost:9006/boards/home/tasks/1/done
{"done":true,"id":1,"title":"buy milk"}
```

## The mount path chooses the actor

`mount` is the start of every URL of the actor, and each parameter of `new` is a part of it. `/boards/home/tasks` goes to the actor `Board("home")`, which Golem creates at the first request. The mount cannot contain a query or a `{*rest}` part, and it has to name every parameter of `new`; otherwise the actor does not compile:

```text
mount: `/boards` has to contain {name}
```

## Each verb has an attribute

The attributes are `@golem.get`, `@golem.post`, `@golem.put_`, `@golem.delete`, `@golem.patch`, `@golem.head` and `@golem.options`. `put_` ends with an underscore. Each takes a `path` below the mount, and may take `headers`, `auth` and `cors`, which the pages on [parameters](./parameters.md) and [authentication and CORS](./auth-and-cors.md) explain.

One method can have several paths, separated by commas: `@golem.get(path: "/count, /books/count")`.

Two endpoints that take the same requests do not compile, also when only the names of their parameters differ:

```text
b: another endpoint takes the same requests as `/a/{n}`
```

## The body is a JSON object of the other parameters

Parameters that the path, the query and the headers do not name come from the body. The body is a JSON object with one key for each of them, also when there is only one: `add` takes `{"title": "buy milk"}`. A bare `"buy milk"` gets a 400 from Golem before the method runs:

```text
{"code":"REQUEST_JSON_BODY_PARSING_FAILED","errors":["Failed parsing json body: [value mismatch at $: expected JSON object for record]"]}
```

A `get` or `head` endpoint cannot have body parameters, and the deriver says so. Golem writes `u64` and `i64` as JSON strings, in requests and in answers: `{"cents": "1250"}`.

The first parameter of a method is the state of the actor, and callers never pass it.

## The result decides the status

| The method returns | Status | Body |
|---|---|---|
| a value | 200 | the value as JSON |
| nothing | 204 | empty |
| `Option<T>` | 200, or 404 for `.None` | the value, or empty |
| a failure of its `fails` | 500 | the failure as JSON, such as `{"id":9}` |
| `golem.Text` or `golem.Binary` | 200 | the text or bytes as they are |

`remove` returns nothing, so it answers 204, and `find` answers 404 for a task that does not exist. `finish` with a wrong number answers 500 with `{"id":9}`. A method that declares several failures puts the name of the type around it, such as `{"NoBread":{"left":6}}`.

## The command line calls the same methods

`golem actor invoke` takes one argument for each parameter, whether it comes from the path or the body over HTTP:

```shell
golem actor invoke 'Board("home")' add '"buy milk"'
golem actor invoke 'Board("home")' finish 7     # { error: { id: 7 } }
```

## Golem describes every endpoint in OpenAPI

`http://docs-web.localhost:9006/openapi.json` is an OpenAPI document with all endpoints of the domain, with their parameters and types.

## A fresh actor for each request

An actor runs one call after the other. For requests that share no state, `ephemeral: true` creates a new actor for each request, so that they do not wait for each other, and Golem keeps nothing of it afterwards:

<!-- snippet: docs/snippets/web/src/board.blood#phantom -->
```blood
/// Every request gets a new actor of its own, so requests run in parallel, and Golem
/// keeps nothing of it afterwards. Its state starts fresh each time.
@derive(golem.Actor)
@golem.Actor(mount: "/previews/{page}", ephemeral: true)
pub service Preview {
    fn new(page: str) -> u32

    @golem.post(path: "/render")
    fn render(mut renders: u32, text: str) -> str
}

pub layer Preview.Live: Preview {
    fn new(page: str) -> u32 { 0 }

    fn render(mut renders: u32, text: str) -> str {
        renders = renders + 1
        "<p>${text}</p> (render ${renders})"
    }
}
```

Every `POST /previews/home/render` answers `(render 1)`, since its actor is new.

`phantom: true` also gives each request a new actor, but a durable one: it stays, with its state and its log, and `golem actor list` shows one `Preview("home")[<uuid>]` for each request that was ever made. Use `ephemeral: true` when nothing has to remain.

`phantom_id` makes phantoms that stay on purpose. It names a query parameter, `"?desk"` here, whose value chooses the phantom, and `phantom_id_optional: true` sends a request without it to the plain actor:

<!-- snippet: docs/snippets/web/src/board.blood#desk -->
```blood
/// The desks of one office. `?desk=<uuid>` chooses a phantom of its own for that
/// desk, which stays and keeps its count. A request without `desk` goes to the
/// office itself. The value has to be a UUID.
@derive(golem.Actor)
@golem.Actor(mount: "/offices/{office}", phantom_id: "?desk", phantom_id_optional: true)
pub service Desk {
    fn new(office: str) -> u64

    /// The next ticket of this desk.
    @golem.post(path: "/tickets")
    fn ticket(mut issued: u64) -> u64
}

pub layer Desk.Live: Desk {
    fn new(office: str) -> u64 { 0 }

    fn ticket(mut issued: u64) -> u64 {
        issued = issued + 1
        issued
    }
}
```

```shell
$ curl -X POST "http://docs-web.localhost:9006/offices/main/tickets?desk=$DESK"
"1"
$ curl -X POST "http://docs-web.localhost:9006/offices/main/tickets?desk=$DESK"
"2"
$ curl -X POST "http://docs-web.localhost:9006/offices/main/tickets?desk=$OTHER"
"1"
$ curl -X POST http://docs-web.localhost:9006/offices/main/tickets
"1"
$ curl -i -X POST "http://docs-web.localhost:9006/offices/main/tickets?desk=3"
HTTP/1.1 400 Bad Request
```

`$DESK` and `$OTHER` are UUIDs: each one is a phantom of its own, which keeps its count. The value has to be a UUID; `?desk=3` gets 400 with `Expected type: UUID`. Like every `u64`, the count goes out as a JSON text.

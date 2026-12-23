# HTTP endpoints

An agent with a mount path answers HTTP requests: each method with a verb attribute becomes an endpoint, and Golem turns the request into a call and the result into a response. Browsers, `curl` and other services can then use the agent without a Golem client.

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

The agent says where it lives and which methods are endpoints:

<!-- snippet: docs/snippets/web/src/board.blood#board -->
```blood
/// A list of tasks. Each board name is an agent of its own.
@derive(golem.Agent)
@golem.Agent(mount: "/boards/{name}")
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

How it works is no different from an agent without HTTP:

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

The agent goes into `golem.yaml` twice: under `agents`, and under `httpApi` for the domain that serves it.

<!-- snippet: docs/snippets/web/golem.yaml#deployment -->
```yaml
httpApi:
  deployments:
    local:
      - subdomain: docs-web  # docs-web.localhost:9006
        agents:
          Board: {}
          Preview: {}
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

## The mount path chooses the agent

`mount` is the start of every URL of the agent, and each parameter of `new` is a part of it. `/boards/home/tasks` goes to the agent `Board("home")`, which Golem creates at the first request. The mount cannot contain a query or a `{*rest}` part, and it has to name every parameter of `new`; otherwise the agent does not compile:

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

The first parameter of a method is the state of the agent, and callers never pass it.

## The result decides the status

| The method returns | Status | Body |
|---|---|---|
| a value | 200 | the value as JSON |
| nothing | 204 | empty |
| `Option<T>` | 200, or 404 for `.None` | the value, or empty |
| a failure of its `fails` | 500 | the failure as JSON, such as `{"id":9}` |
| `golem.Text` or `golem.Binary` | 200 | the text or bytes as they are |

`remove` returns nothing, so it answers 204, and `find` answers 404 for a task that does not exist. `finish` with a wrong number answers 500 with `{"id":9}`.

## The command line calls the same methods

`golem agent invoke` takes one argument for each parameter, whether it comes from the path or the body over HTTP:

```shell
golem agent invoke 'Board("home")' add '"buy milk"'
golem agent invoke 'Board("home")' finish 7     # { error: { id: 7 } }
```

## Golem describes every endpoint in OpenAPI

`http://docs-web.localhost:9006/openapi.json` is an OpenAPI document with all endpoints of the domain, with their parameters and types.

## Phantoms answer requests in parallel

An agent runs one call after the other. For requests that share no state, `phantom: true` creates a new agent for each request, so that they do not wait for each other:

<!-- snippet: docs/snippets/web/src/board.blood#phantom -->
```blood
/// Every request gets a new agent of its own, so requests run in parallel.
/// Its state starts fresh each time.
@derive(golem.Agent)
@golem.Agent(mount: "/previews/{page}", phantom: true)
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

Every `POST /previews/home/render` answers `(render 1)`, since its agent is new.

---
name: golem-add-http-endpoint-blood
description: Exposes the methods of a Blood Golem actor (agent) as a REST API with `@golem.Actor(mount: ..)` and `@golem.get`/`post`/`put_`/`delete`, and deploys it under `httpApi` in golem.yaml. Covers `ephemeral: true` and phantoms for parallel requests. Use when the user wants HTTP endpoints, a URL for an actor, curl access, a JSON API, status codes such as 404 or 204, or phantom actors per request. For path, query, header and body details load golem-http-params-blood; for whole requests and static files load golem-http-router-blood.
---

# HTTP endpoints for a Blood actor

An actor gets a base path with `mount` in `@golem.Actor(..)`, and each method that is an endpoint gets one attribute with its verb. Everything is checked while the actor compiles, so `blood check` names a wrong path before Golem sees it.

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

## Rules that are easy to get wrong

- Every parameter of `new` must appear in `mount` as `{name}`, and `mount` cannot have a query or `{*rest}`. Golem creates or finds the actor from these values, such as `Board("home")` for `/boards/home/..`.
- The verbs are `@golem.get`, `post`, `put_` (with an underscore), `delete`, `patch`, `head` and `options`. Each takes `path:`, and optionally `headers:`, `auth:` and `cors:`. `path: "/a, /b"` makes two endpoints for one method.
- Parameters that the path, query and headers do not name come from the body, which is a JSON object keyed by parameter name even for one parameter: `add` above takes `{"title": "buy milk"}`, not `"buy milk"` (that is a 400). A `get` or `head` endpoint with a body parameter does not compile.
- Two endpoints that differ only in the names of their parameters, such as `/tasks/{id}` and `/tasks/{n}`, do not compile.
- A `u64` or `i64` travels as a JSON string in bodies and answers: `{"cents": "1250"}`.
- The first parameter is the state, as in every method (`tasks: Vec<Task>` reads it, `mut tasks` changes it, `mut cx: golem.Cx<S>` can also wait). Callers never pass it.

## Results become statuses

- A value: 200 with the value as JSON.
- No result: 204 with an empty body.
- `Option<T>`: 200, or 404 with an empty body for `.None`.
- A method that `fails { E }`: 500 with the failure as JSON, such as `{"id":9}` for `NoTask { id: 9 }`. A method that declares several failures puts the name of the type around it, such as `{"NoBread":{"left":6}}`.
- `golem.Text` and `golem.Binary` are sent as they are, not as JSON: see golem-http-params-blood.

Types in parameters and results derive `golem.Schema`.

## Deploy

The actor goes under `agents:` and under `httpApi`. The subdomain `docs-web` serves at `http://docs-web.localhost:9006` on a local server:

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

Then `golem deploy --yes`, and try it:

```shell
curl -H 'Content-Type: application/json' -d '{"title":"buy milk"}' http://docs-web.localhost:9006/boards/home/tasks
curl -i http://docs-web.localhost:9006/boards/home/tasks/9      # 404
curl http://docs-web.localhost:9006/openapi.json               # every endpoint of the domain
```

The command line calls the same methods with one argument for each parameter: `golem actor invoke 'Board("home")' add '"buy milk"'`.

## A fresh actor for each request

An actor runs its calls one after another. When requests do not share state, `ephemeral: true` gives each request a new actor that Golem does not keep, so they run in parallel:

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

Each call of `render` answers `(render 1)`.

Do not use `phantom: true` for this: it also gives each request a new actor, but a durable one, so one actor with its state and log stays behind for every request (`golem actor list` shows them). Use phantoms when the actors should stay, as with `phantom_id`, whose query parameter chooses the phantom; the value must be a UUID (else 400), and `phantom_id_optional: true` sends requests without it to the plain actor:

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

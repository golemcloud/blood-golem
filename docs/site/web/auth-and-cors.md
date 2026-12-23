# Authentication and CORS

`auth: true` lets only signed-in people call an endpoint, and a `Principal` parameter tells the method who it is. `cors` lets web pages of other sites call the endpoints from a browser.

## A notebook for signed-in people

<!-- snippet: docs/snippets/web/src/notebook.blood#notebook -->
```blood
/// Notes that only signed-in people may write. Pages of `https://app.example.com`
/// may call every endpoint from a browser.
@derive(golem.Agent)
@golem.Agent(mount: "/notebooks/{owner}", auth: true, cors: "https://app.example.com")
pub service Notebook {
    fn new(owner: str) -> Vec<str>

    /// Needs a session, as the mount says. Golem fills `who` in; callers do not pass it.
    @golem.post(path: "/notes")
    fn write(mut notes: Vec<str>, who: golem.agent.common.Principal, text: str) -> u32

    @golem.get(path: "/notes")
    fn read(notes: Vec<str>) -> Vec<str>

    /// Open to everybody, and to pages of one more site.
    @golem.get(path: "/health", auth: false, cors: "https://status.example.com")
    fn health(notes: Vec<str>) -> str
}
```

<!-- snippet: docs/snippets/web/src/notebook.blood#principal -->
```blood
pub layer Notebook.Live: Notebook {
    fn new(owner: str) -> Vec<str> { [] }

    fn write(mut notes: Vec<str>, who: golem.agent.common.Principal, text: str) -> u32 {
        let author = match who {
            .Oidc(user) => user.name ?? user.sub,
            .Agent(_) => "an agent",
            .GolemUser(_) => "a developer",
            .Anonymous => "nobody",
        }
        notes.push("${author}: ${text}")
        notes.len().to_u32()
    }

    fn read(notes: Vec<str>) -> Vec<str> { notes.clone() }

    fn health(notes: Vec<str>) -> str { "ok" }
}
```

While developing, a header stands in for a real sign-in:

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

```shell
$ curl -i -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes
HTTP/1.1 401 Unauthorized
$ curl -H 'X-Test-Auth: {"subject":"u1","name":"Ada"}' -H 'Content-Type: application/json' \
    -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes
1
$ curl http://docs-web.localhost:9006/notebooks/ada/health
"ok"
```

## auth on the mount covers every endpoint

`auth: true` in `@golem.Agent(..)` protects all endpoints of the agent. `auth: true` on one endpoint protects only that one, and `auth: false` on an endpoint opens it although the mount is protected, as `/health` above. A request without a session gets 401, and the method does not run.

## Golem fills in the Principal

A parameter of the type `golem.agent.common.Principal` is not part of the request. Golem passes the caller:

- `.Oidc(user)`: a person who signed in. `user.sub` and `user.issuer` name them; `name`, `email`, `email_verified`, `given_name`, `family_name`, `picture` and `preferred_username` are options, and `claims` holds all claims as JSON.
- `.Agent(..)`: another agent called the method.
- `.GolemUser(..)`: a developer called it, for example with `golem agent invoke`.
- `.Anonymous`: nobody is known.

The command line leaves the parameter out: `golem agent invoke 'Notebook("ada")' write '"hello"'`.

## golem.yaml says how people sign in

Code with `auth: true` needs one of two settings for the agent under `httpApi`:

- `securityScheme: <name>` names an OIDC provider, such as Google or a provider of your own, that `golem api security-scheme create` has registered for the environment.
- `testSessionHeaderName: X-Test-Auth` takes the session from a header, as JSON. Only `subject` is needed; a plain text instead of JSON gets a 400.

::: warning
Anybody can send any session in the test header. Use `testSessionHeaderName` only on a local server.
:::

## cors lists the origins of other sites

`cors` is one text with origins separated by commas, such as `"https://app.example.com, https://admin.example.com"`, or `"*"` for every origin. On the mount it holds for every endpoint. On an endpoint it adds to the origins of the mount: `/health` above allows `https://app.example.com` and `https://status.example.com`.

Golem answers the preflight request of a browser itself, without calling the method:

```shell
$ curl -i -X OPTIONS -H 'Origin: https://app.example.com' -H 'Access-Control-Request-Method: POST' \
    -H 'Access-Control-Request-Headers: content-type' http://docs-web.localhost:9006/notebooks/ada/notes
HTTP/1.1 204 No Content
access-control-allow-origin: https://app.example.com
access-control-allow-methods: POST
access-control-allow-headers: content-type
access-control-allow-credentials: true
access-control-max-age: 3600
```

## CORS does not keep callers out

A request from an origin that is not allowed still reaches the method, and gets its answer without `access-control-allow-origin`. The browser then hides the answer from the page; `curl` and servers see it all the same. Protect endpoints with `auth`, and use `cors` so that your own pages work.

Routers take `auth` and `cors` in `@golem.Router(..)` in the same way. See [routers](./routers.md).

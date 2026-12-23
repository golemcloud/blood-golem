---
name: golem-add-http-auth-blood
description: Requires signed-in users on the HTTP endpoints of a Blood Golem agent or router with `auth: true`, and tells the method who called through a `golem.agent.common.Principal` parameter. Covers mount-level and endpoint-level auth, `auth: false` exceptions, the test session header for local development, and security schemes in golem.yaml. Use when the user asks for login, authentication, OIDC, protected endpoints, or the identity of the caller.
---

# Authentication on endpoints

`auth: true` in `@golem.Agent(..)` protects every endpoint of the agent; on one endpoint it protects only that one, and `auth: false` there opens it again. A request without a session gets 401 before the method runs.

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

## Who called

A parameter of type `golem.agent.common.Principal` in a method is filled in by Golem. HTTP clients and `golem agent invoke` do not pass it: `golem agent invoke 'Notebook("ada")' write '"hello"'` has one argument.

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

`.Oidc(user)` has `sub`, `issuer`, and options such as `name`, `email` and `preferred_username`. Check the case before you trust a name: an agent or a developer can call the same method.

A router takes `auth:` in `@golem.Router(..)` and a `Principal` parameter in its handler in the same way (golem-http-router-blood).

## golem.yaml decides how people sign in

`auth: true` in the code needs one of two settings for the agent under `httpApi`:

- `securityScheme: <name>`, a scheme for an OIDC provider that `golem api security-scheme create` made. See golem-configure-api-domain.
- `testSessionHeaderName: X-Test-Auth` while developing. The header carries the session as JSON:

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
curl -H 'X-Test-Auth: {"subject":"u1","name":"Ada"}' -H 'Content-Type: application/json' \
  -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes     # 200
curl -i -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes   # 401
```

A plain text instead of JSON in the test header is a 400. Never deploy `testSessionHeaderName` to a public environment: anybody can claim any identity with it.

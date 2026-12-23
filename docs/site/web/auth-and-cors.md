# Authentication and CORS

`auth: true` lets only signed-in people call an endpoint, and a `Principal` parameter tells the method who it is. Whether that person may do what they ask is up to the method. `cors` lets web pages of other sites call the endpoints from a browser.

## A notebook that only its owner can use

<!-- snippet: docs/snippets/web/src/notebook.blood#types -->
```blood
/// Who may sign in: `golem.yaml` names the provider of the sessions.
@derive(golem.Config)
pub struct NotebookConfig { pub issuer: str }

/// A notebook belongs to one person: the subject `owner` at the provider `issuer`.
@derive(std.Json)
pub struct Notes {
    pub owner: str,
    pub issuer: str,
    pub lines: Vec<str>,
}

/// The caller is not the owner of the notebook.
@derive(golem.Schema, Eq, Show)
pub struct NotYours { pub who: str }
```

<!-- snippet: docs/snippets/web/src/notebook.blood#notebook -->
```blood
/// Notes that only their owner may read and write. Pages of `https://app.example.com`
/// may call every endpoint from a browser.
@derive(golem.Actor)
@golem.Actor(mount: "/notebooks/{owner}", auth: true, cors: "https://app.example.com")
pub service Notebook {
    fn new(owner: str, settings: golem.Settings<NotebookConfig>) -> Notes

    /// Needs a session, as the mount says. Golem fills `who` in; callers do not pass it.
    @golem.post(path: "/notes")
    fn write(mut notes: Notes, who: golem.agent.common.Principal, text: str) -> u32 fails { NotYours }

    @golem.get(path: "/notes")
    fn read(notes: Notes, who: golem.agent.common.Principal) -> Vec<str> fails { NotYours }

    /// Open to everybody, and to pages of one more site.
    @golem.get(path: "/health", auth: false, cors: "https://status.example.com")
    fn health(notes: Notes) -> str
}
```

<!-- snippet: docs/snippets/web/src/notebook.blood#principal -->
```blood
/// Lets only the owner through. A session proves who somebody is, nothing more:
/// every person who can sign in at the provider has one.
fn check_owner(notes: Notes, who: golem.agent.common.Principal) fails { NotYours } {
    match who {
        .Oidc(user) => {
            if user.issuer != notes.issuer || user.sub != notes.owner {
                fail NotYours { who: "${user.sub} at ${user.issuer}" }
            }
        },
        .Agent(_) => fail NotYours { who: "an actor" },
        .GolemUser(_) => fail NotYours { who: "a developer" },
        .Anonymous => fail NotYours { who: "nobody" },
    }
}

pub layer Notebook.Live: Notebook needs { golem.Api } {
    fn new(owner: str, settings: golem.Settings<NotebookConfig>) -> Notes {
        // Without a setting nobody matches, so the notebook stays closed.
        let issuer = try { settings.get()?.issuer } catch { _ => "" }
        Notes { owner: owner.clone(), issuer, lines: [] }
    }

    fn write(mut notes: Notes, who: golem.agent.common.Principal, text: str) -> u32 fails { NotYours } {
        check_owner(notes, who)?
        notes.lines.push(text.clone())
        notes.lines.len().to_u32()
    }

    fn read(notes: Notes, who: golem.agent.common.Principal) -> Vec<str> fails { NotYours } {
        check_owner(notes, who)?
        notes.lines.clone()
    }

    fn health(notes: Notes) -> str { "ok" }
}
```

The setting names the provider whose sessions count:

<!-- snippet: docs/snippets/web/golem.yaml#notebook -->
```yaml
agents:
  Notebook:
    config:
      # The issuer of the sessions of the test header.
      issuer: "http://test-idp.com"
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

```shell
$ curl -i -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes
HTTP/1.1 401 Unauthorized
$ curl -H 'X-Test-Auth: {"subject":"ada"}' -H 'Content-Type: application/json' \
    -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes
1
$ curl -H 'X-Test-Auth: {"subject":"bob"}' -H 'Content-Type: application/json' \
    -d '{"text":"mine now"}' http://docs-web.localhost:9006/notebooks/ada/notes
{"who":"bob at http://test-idp.com"}
$ curl -H 'X-Test-Auth: {"subject":"ada"}' http://docs-web.localhost:9006/notebooks/ada/notes
["hello"]
$ curl http://docs-web.localhost:9006/notebooks/ada/health
"ok"
```

## auth on the mount covers every endpoint

`auth: true` in `@golem.Actor(..)` protects all endpoints of the actor. `auth: true` on one endpoint protects only that one, and `auth: false` on an endpoint opens it although the mount is protected, as `/health` above. A request without a session gets 401, and the method does not run.

## A session proves who, not what

`auth: true` is authentication only. Every person who can sign in at the provider gets past it, with any URL: without `check_owner`, Bob could read and write `/notebooks/ada`. A method that serves one person, or one group, compares the `Principal` with what it expects, and refuses everybody else.

::: warning
Compare `user.issuer` and `user.sub` together. A subject is unique only at its issuer, and a name or an email address can be changed or chosen by the user.
:::

A refusal is a failure of the method, so the caller gets 500 with the failure as JSON, `{"who":"bob at http://test-idp.com"}` above: an endpoint of an actor cannot choose another status. A [router](./routers.md) can answer 403.

## Golem fills in the Principal

A parameter of the type `golem.agent.common.Principal` is not part of the request. Golem passes the caller:

- `.Oidc(user)`: a person who signed in. `user.sub` and `user.issuer` name them; `name`, `email`, `email_verified`, `given_name`, `family_name`, `picture` and `preferred_username` are options, and `claims` holds all claims as JSON.
- `.Agent(..)`: another actor called the method.
- `.GolemUser(..)`: a developer called it, for example with `golem actor invoke`.
- `.Anonymous`: nobody is known.

The command line leaves the parameter out: `golem actor invoke 'Notebook("ada")' write '"hello"'` passes a `.GolemUser`, which the notebook refuses with `{ error: { who: "a developer" } }`.

## golem.yaml says how people sign in

Code with `auth: true` needs one of two settings for the actor under `httpApi`:

- `securityScheme: <name>` names an OIDC provider, such as Google or a provider of your own, registered for the environment.
- `testSessionHeaderName: X-Test-Auth` takes the session from a header, as JSON. Only `subject` is needed, and the issuer is `http://test-idp.com` unless the session names another one; a plain text instead of JSON gets a 400.

A security scheme for Google, whose redirect URL is on the domain of the deployment:

```shell
golem api security-scheme create google-login --provider-type google \
  --client-id <id>.apps.googleusercontent.com --client-secret <secret> \
  --redirect-url http://docs-web.localhost:9006/auth/callback \
  --scope openid --scope email --scope profile
```

Then `securityScheme: google-login` replaces `testSessionHeaderName` for the actor, and `golem deploy --yes` applies it. A request without a session is now redirected to Google's sign-in page (302), and Golem takes the answer at `/auth/callback`. The issuer of these sessions is Google's, `https://accounts.google.com`, so the setting `issuer` has to change with it. The path of the redirect URL is free, as long as no route of the domain uses it. HTTP redirect URLs are allowed only for `localhost` names and loopback addresses. An actor type can be in one HTTP deployment per environment only.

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

---
name: golem-add-http-auth-blood
description: Requires signed-in users on the HTTP endpoints of a Blood Golem actor (agent) or router with `auth: true`, and tells the method who called through a `golem.agent.common.Principal` parameter. Covers mount-level and endpoint-level auth, `auth: false` exceptions, checking that the caller owns the resource, the test session header for local development, and creating a security scheme for a real OIDC sign-in. Use when the user asks for login, authentication, OIDC, protected endpoints, or the identity of the caller.
---

# Authentication on endpoints

`auth: true` in `@golem.Actor(..)` protects every endpoint of the actor; on one endpoint it protects only that one, and `auth: false` there opens it again. A request without a session gets 401 before the method runs.

`auth: true` is authentication only: every person who can sign in at the provider gets past it, with any URL. When a resource belongs to somebody, the method must compare the caller with the owner and refuse everybody else, as `check_owner` below does.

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

## Who called

A parameter of type `golem.agent.common.Principal` in a method is filled in by Golem. HTTP clients and `golem actor invoke` do not pass it: `golem actor invoke 'Notebook("ada")' write '"hello"'` has one argument, and passes a `.GolemUser`, which this notebook refuses.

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

`.Oidc(user)` has `sub`, `issuer`, and options such as `name`, `email` and `preferred_username`. Identify a person by `issuer` and `sub` together: a subject is unique only at its issuer, and a name or an email can be changed by the user. An actor or a developer can call the same method, so decide for each case of `Principal`. A refusal is a declared failure, so the HTTP caller gets 500 with it as JSON, here `{"who":"bob at http://test-idp.com"}`; a router can answer 403 instead.

A router takes `auth:` in `@golem.Router(..)` and a `Principal` parameter in its handler in the same way (golem-http-router-blood).

## golem.yaml decides how people sign in

`auth: true` in the code needs one of two settings for the actor under `httpApi`:

- `securityScheme: <name>`, a scheme for an OIDC provider of the environment. Create one with the command below; golem-configure-api-domain covers domains and schemes.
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

The setting `issuer` of the notebook names the provider whose sessions count. Sessions of the test header have the issuer `http://test-idp.com`:

<!-- snippet: docs/snippets/web/golem.yaml#notebook -->
```yaml
agents:
  Notebook:
    config:
      # The issuer of the sessions of the test header.
      issuer: "http://test-idp.com"
```

```shell
curl -H 'X-Test-Auth: {"subject":"ada"}' -H 'Content-Type: application/json' \
  -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes     # 200: 1
curl -H 'X-Test-Auth: {"subject":"bob"}' -H 'Content-Type: application/json' \
  -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes     # 500: {"who":"bob at http://test-idp.com"}
curl -i -d '{"text":"hello"}' http://docs-web.localhost:9006/notebooks/ada/notes   # 401
```

A plain text instead of JSON in the test header is a 400. Never deploy `testSessionHeaderName` to a public environment: anybody can claim any identity with it.

## A real sign-in

Register the provider as a security scheme of the environment. The redirect URL is on the domain of the deployment, at a path no route uses; HTTP is allowed only for `localhost` names:

```shell
golem api security-scheme create google-login --provider-type google \
  --client-id <id>.apps.googleusercontent.com --client-secret <secret> \
  --redirect-url http://docs-web.localhost:9006/auth/callback \
  --scope openid --scope email --scope profile
```

Replace `testSessionHeaderName: X-Test-Auth` with `securityScheme: google-login` for the actor, set the `issuer` to `https://accounts.google.com`, and run `golem deploy --yes`. A request without a session is then redirected (302) to Google's sign-in page. An actor type can be in one HTTP deployment per environment only.

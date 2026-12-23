---
name: golem-add-cors-blood
description: Lets web pages of other origins call the HTTP endpoints of a Blood Golem actor (agent) or router, with `cors:` in `@golem.Actor(..)`, `@golem.Router(..)` or on one endpoint. Use when a browser reports a CORS error, or the user wants a front end on another domain, allowed origins, or preflight requests.
---

# CORS for endpoints

`cors:` is one text with the allowed origins, separated by commas. On the mount it applies to every endpoint; on an endpoint it adds origins to those of the mount.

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

Here `/health` allows both `https://app.example.com` and `https://status.example.com`, and `/notes` only the first. `cors: "*"` allows every origin.

## What Golem does with it

- Golem answers the preflight `OPTIONS` request itself, with 204, `Access-Control-Allow-Origin` set to the asking origin, the method, the requested headers, `Access-Control-Allow-Credentials: true` and `Access-Control-Max-Age: 3600`. The method is not called.
- A normal request from an allowed origin gets `Access-Control-Allow-Origin` and `Access-Control-Allow-Credentials`. One from another origin still runs and gets its answer, without these headers, so the browser hides it from the page. CORS protects users of browsers, not the actor: use `auth: true` (golem-add-http-auth-blood) to keep callers out.
- An origin is a scheme, host and port: `https://app.example.com`, with no path and no `/` at the end.

Check it after `golem deploy --yes`:

```shell
curl -i -X OPTIONS -H 'Origin: https://app.example.com' \
  -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type' \
  http://docs-web.localhost:9006/notebooks/ada/notes
```

Routers take `cors:` in `@golem.Router(..)` in the same way.

---
name: golem-configure-api-domain
description: "Publishes the HTTP routes of Blood actors (agents) on a domain with the httpApi section of golem.yaml, and tests them with curl and the generated OpenAPI. Use when HTTP endpoints of an actor should be reachable, when choosing a subdomain or custom domain, setting up a test sign-in header or security scheme, or when routes answer 404."
---

# Serving actors over HTTP

Routes come from the code: `@golem.Actor(mount: "/shelves/{name}")` on the service and `@golem.get(path: ..)` or `@golem.post(path: ..)` on methods (load `golem-add-http-endpoint-blood`). They answer only once `golem.yaml` lists the actor in an HTTP deployment:

```yaml
httpApi:
  deployments:
    local:                       # the environment
      - subdomain: docs-cli      # docs-cli.localhost:9006 on the local server
        agents:
          Shelf: {}
```

Then `golem deploy --yes`. The first deployment registers the domain.

- `subdomain` is one DNS label. On the built-in local server it becomes `<label>.localhost:9006`. With `server: local` on other ports, `localServer.customRequestPort` sets the port (load `golem-local-dev-server`).
- `domain:` instead of `subdomain` takes a full host with port, such as `features.localhost:9006` or `api.example.com`.
- One list per environment; another environment needs its own entry.

## Calling it

```shell
curl -X POST http://docs-cli.localhost:9006/shelves/pantry/put \
  -H 'content-type: application/json' \
  -d '{"item": {"name": "tea", "count": 3, "keep": "Dry"}}'
curl http://docs-cli.localhost:9006/shelves/pantry/items
curl http://docs-cli.localhost:9006/openapi.yaml
```

The JSON of Blood values over HTTP differs from the CLI syntax:

- The body is an object with one field per parameter: `{"item": ...}`, even for one parameter.
- An enum case without fields is a string with the Blood name, `"Dry"`; with fields `{"Frozen": {"below": -18}}`.
- `.None` is `null` or a left-out field.
- `u64` and `i64` are strings: `{"by": "2"}`. `{"by": 2}` fails with `expected canonical unsigned integer string`.
- A failure of a method with `fails { .. }` answers status 500 with the failure as body, such as `{"limit":"1000"}`.

`/openapi.yaml` lists every route of the deployment with its schemas and the doc comments of the Blood code.

## Sign-in

For routes with `auth: true`, an actor entry takes one of:

```yaml
agents:
  Gallery:
    testSessionHeaderName: X-Test-Auth     # for development
  Vault:
    securityScheme: my-oidc                # a real OIDC provider
```

With the test header, the caller sends a JSON session; only `subject` is needed:

```shell
curl -H 'X-Test-Auth: {"subject":"ana"}' http://my-shop.localhost:9006/gallery/main/visitor
```

Without the header such a route answers 401, and a header that is no JSON object 400.

## Security schemes

A security scheme belongs to one environment of one application: create it in the application folder, with `-E` for another environment, before the deployment that names it. Other applications do not see it.

```shell
golem api security-scheme create my-oidc --provider-type google \
  --client-id ID --client-secret SECRET --scope openid --scope email \
  --redirect-url http://my-shop.localhost:9006/auth/callback
golem api security-scheme list
```

- `--provider-type` is `google`, `facebook`, `microsoft`, `gitlab` or `custom`; `custom` also needs `--custom-provider-name` and `--custom-issuer-url`.
- `--scope` once per scope.
- `--update-existing` changes a scheme of the same name instead of failing.
- `--login-mode cookie` (the default): a request without a session answers 302 to the provider's sign-in page.
- `--login-mode authorization-code-pkce` with `--frontend-origin` and `--frontend-redirect-uri` (each repeatable): for a single-page app that sends `Authorization: Bearer <token>`. A request without a valid token answers 401 with `www-authenticate: Bearer`.

A `securityScheme` name that does not exist is not refused: the deployment succeeds and the actor's routes answer 503 with an empty body. Check the name with `golem api security-scheme list` when protected routes answer 503.

## Errors

- A route answers 404: the actor is missing from the deployment of this environment, or the domain is another one.
- `HTTP_API_MISSING_AGENT_TYPE`: the deployment names an actor type that no component has.
- 400 `REQUEST_JSON_BODY_PARSING_FAILED` with `unknown variant case`: an enum case in other casing than in Blood.

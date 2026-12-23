---
name: golem-configure-mcp-server
description: "Exposes Blood actors (agents) as an MCP server with the mcp section of golem.yaml, and tests it with curl. Use when the user wants Claude, an IDE or another MCP client to use their actors as MCP tools or resources, asks for an MCP endpoint, or when MCP tools are missing or get wrong arguments."
---

# Blood actors as an MCP server

Golem turns the methods of listed actors into MCP tools and resources; the Blood code needs nothing extra.

```yaml
mcp:
  deployments:
    local:
      - subdomain: docs-cli     # http://docs-cli.localhost:9007/mcp
        agents:
          Shelf: {}
```

After `golem deploy --yes` the server speaks the Streamable HTTP transport at `/mcp` on port 9007 of the local server (`localServer.mcpPort` for another port).

## How methods map

- A method with parameters, or one without `@golem.read_only`, becomes an MCP tool named `Agent-method`, in the Blood spelling: `Shelf-take`, `Shelf-put`. The arguments of `new` are added to its input: `{"name": "pantry", "item": "tea", "count": 1}`.
- A `@golem.read_only` method without parameters becomes a resource template: `golem://Shelf/district/{name}`.
- Doc comments of the methods become the descriptions.

## Gotcha: parameter names

Constructor and method parameters share one input object. When a method has a parameter with the same name as a parameter of `new` (both `name`, say), the MCP tool gets only one field, and the method receives the constructor's value. Seen with Golem 1.6.5: `Shelf-take` with `take(name: str, ..)` took the item named like the shelf. Give method parameters other names than those of `new`.

## Trying it with curl

```shell
url=http://docs-cli.localhost:9007/mcp
h='-H content-type:application/json -H accept:application/json,text/event-stream'
curl -s -D headers.txt $h $url -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1"}}}'
session=$(sed -n 's/^mcp-session-id: *//ip' headers.txt | tr -d '\r')
curl -s $h -H "mcp-session-id: $session" $url -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
curl -s $h -H "mcp-session-id: $session" $url -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
curl -s $h -H "mcp-session-id: $session" $url -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"Shelf-take","arguments":{"name":"pantry","item":"tea","count":1}}}'
```

Answers come as server-sent events (`data: {...}`). A result of a method with `fails { .. }` is `{"value":{"ok":1}}` or `{"value":{"err":{...}}}`, with `isError: false` in both cases. `resources/read` with `{"uri":"golem://Shelf/district/pantry"}` reads a resource.

## Sign-in

An actor entry can take `securityScheme: NAME` for OAuth, created with `golem api security-scheme create` (load `golem-configure-api-domain`).

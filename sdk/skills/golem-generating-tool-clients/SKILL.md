---
name: golem-generating-tool-clients
description: "Explains how Blood agents get clients for Golem tools (functions), since Golem generates none for Blood: the typed T.Client of a Blood tool definition, or a dynamic client. Use when asked to generate, import or wire a typed client for a tool such as bash, grep or an MCP import, or when dependencies.tools in golem.yaml seems to do nothing."
---

# Tool clients in Blood

Golem's CLI generates tool clients during `golem build` for its own languages, selected by `components.NAME.dependencies.tools` in `golem.yaml`. It has no generator for Blood. With Golem 1.6.5, `dependencies: { tools: [bash] }` on a Blood component is accepted, and `golem build` generates nothing and reports nothing. Do not add it, and do not look for generated files in `golem-temp/bridge-sdk`.

A Blood agent gets a client in one of two ways instead.

## Typed: `T.Client` of a Blood definition

`@derive(golem.Tool)` on a Blood service writes the tool's interface and a client, `T.Client`, with one method per command. A caller opens it with `let grep = Grep.Client.new()?`, closes it with `defer Grep.Client.close(move grep)`, and calls a command as `grep.count(mut io, "apple", lines)?`.

The caller needs the Blood definition of the tool: in its own package, or in a Blood package it depends on (load `golem-add-blood-package`). This works for tools written in Blood. Load `golem-call-tool-blood` for the calls, streams and errors.

## Dynamic: any tool by name

For a tool that has no Blood definition (`bash`, an MCP import, a tool of another language), look it up at run time: `golem.tool_types()` lists the tools the agent may call, `golem.tool_type("bash")` finds one, and its commands take and return JSON that is checked against the tool's schema. Load `golem-call-tool-blood` for the API.

## In `golem.yaml` either way

A client finds nothing unless the agent may call the tool. List the tool under the calling component (or agent):

```yaml
components:
  my-shop:main:
    dir: .
    templates: blood
    tools:
      grep: {}
```

and, for a tool implemented by a component of this application, declare it at the top level:

```yaml
tools:
  grep: {}
```

Load `golem-edit-manifest` for the rest of the manifest.

---
name: golem-generating-tool-clients
description: "Explains how Blood actors (agents) get clients for Golem functions (tools), since Golem generates none for Blood: the typed T.Client of a function defined in Blood, or a dynamic client. Use when asked to generate, import or wire a typed client for a function such as bash, grep or an MCP import, or when dependencies.tools in golem.yaml seems to do nothing."
---

# Function clients in Blood

Golem's CLI generates clients of Golem functions during `golem build` for its own languages, selected by `components.NAME.dependencies.tools` in `golem.yaml`. It has no generator for Blood. With Golem 1.6.5, `dependencies: { tools: [bash] }` on a Blood component is accepted, and `golem build` generates nothing and reports nothing. Do not add it, and do not look for generated files in `golem-temp/bridge-sdk`.

A Blood actor gets a client in one of two ways instead.

## Typed: `T.Client` of a Blood definition

`@derive(golem.Function)` on a Blood service writes the function's interface and a client, `T.Client`, with one method per command. A caller opens it with `let grep = Grep.Client.new()?`, closes it with `defer Grep.Client.close(move grep)`, and calls a command as `grep.count(mut io, "apple", lines)?`.

The caller needs the Blood definition of the function: in its own package, or in a Blood package it depends on (load `golem-add-blood-package`). This works for Golem functions written in Blood. Load `golem-call-tool-blood` for the calls, streams and errors.

## Dynamic: any function by name

For a function that has no Blood definition (`bash`, an MCP import, a function of another language), look it up at run time: `golem.function_types()` lists the functions the actor may call, `golem.function_type("bash")` finds one, and its commands take and return JSON that is checked against the function's schema. Load `golem-call-tool-blood` for the API.

## In `golem.yaml` either way

A client finds nothing unless the actor may call the function. List the function under the calling component (or actor):

```yaml
components:
  my-shop:main:
    dir: .
    templates: blood
    tools:
      grep: {}
```

and, for a function implemented by a component of this application, declare it at the top level:

```yaml
tools:
  grep: {}
```

Load `golem-edit-manifest` for the rest of the manifest.

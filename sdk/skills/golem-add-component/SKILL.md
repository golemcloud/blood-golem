---
name: golem-add-component
description: "Adds a second Blood component to a Golem application with ./golem-blood component, or another agent to an existing component. Use when the user wants a new component, service, module or agent next to the existing ones, or wants to split an application into several components."
---

# Adding a component or an agent

`golem new --template ...` has no Blood template; use the script that every Blood application has.

## Another agent in the same component

Usually no new component is needed: one component can hold many agents. Write the new service and its layer (load `golem-add-agent-blood`), then register it in `src/main.blood` in three places:

<!-- snippet: docs/snippets/cli/src/main.blood#main -->
```blood
/// The entry point of the component. For another agent, add it to `needs` and `serve` of
/// `App`, and its layer to the last `provide`.
namespace docs_cli.main;

/// Everything this component offers.
layer App: golem.Component needs { golem.Api, docs_cli.Shelf } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } {
        docs_cli.Shelf.serve(mut call)?
    }
}

/// Golem enters the component here.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_cli.Shelf.Live, App } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

A missing `needs` entry or layer fails `blood check`. A missing `serve` line compiles, but Golem never learns about the agent: `golem agent-type list` lacks it. Add the layer to the `provide` in `src/main_tests.blood` too.

## A new component

Components are separate WebAssembly files with their own package. Use one when parts must be deployed or updated apart, or need different packages.

```shell
./golem-blood component billing billing
```

The first argument is the package and namespace name (small letters, digits and `_`), the second the folder. The script refuses other names and a folder that is not empty. It creates `billing/package.blood` with the same SDK release that `package.lock` of the first package names, and the template sources with an agent called `BillingCounter` on `/billing-counters/{name}`. The name differs from `Counter` on purpose: agent type names are unique in an environment, across components.

The script prints what to add to `golem.yaml`; it does not change the file:

```yaml
components:
  my-shop:billing:
    dir: billing
    templates: blood

agents:
  BillingCounter: {}
```

Merge it into the existing `components:` and `agents:` sections. Add the agent to `httpApi` too if its routes should be served.

The first component can keep `dir: .`. Its Blood package does not include `billing/`, because that folder has its own `package.blood`. Run `blood test` in each package folder.

## After adding

```shell
blood test && (cd billing && blood test)
golem deploy --yes
golem agent invoke 'BillingCounter("march")' add 5
```

Do not pass `--reset` here unless every agent of the application is disposable: it deletes the agents of all deployed components.

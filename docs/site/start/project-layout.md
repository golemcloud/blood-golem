# Project layout

A Blood application is one or more Blood packages plus a `golem.yaml` that tells Golem how they become components and what to deploy. This page names every file that `golem-blood new my-shop` writes and what reads it.

```text
my-shop/
├── golem.yaml            Golem: components, actors, environments, deployments
├── .golem-blood.blood    the program that `golem build` runs; keep it in Git
├── package.blood         Blood: the package, its dependencies
├── package.lock          Blood: the exact versions, including the SDK release
├── src/
│   ├── counter.blood     the actor's interface: types and the service
│   ├── live.blood        the actor's implementation: a layer
│   ├── main.blood        the component's entry point
│   ├── counter_tests.blood
│   └── main_tests.blood
├── AGENTS.md             notes for coding agents
├── .agents/skills/       skills for coding agents; .claude/skills links here
├── .gitignore            ignores .blood/ and golem-temp/
├── .blood/               (generated) fetched packages and compiler caches
└── golem-temp/           (generated) what `golem build` makes
```

## The Blood package is the component

The folder of a component is a normal Blood package. Its name, here `my_shop`, is also the namespace of its code (`namespace my_shop;`), and the namespace of the entry point is `my_shop.main`. The SDK is the dependency `golem`, from Git at a release tag:

```text
Package {
    name: "my_shop"
    test_deps: [Dep { name: "verify", source: .Blood }]
    ffi: Ffi { symbols: ["blood_dispatch"] }
    deps: [Dep { name: "golem", source: .Git { url: "https://github.com/golemcloud/blood-golem.git", tag: "v0.1.0", path: "sdk" }, allow_ffi: true }]
}
```

`ffi` exports `blood_dispatch`, the function in `src/main.blood` that Golem calls. `allow_ffi` lets the SDK reach Golem's host functions. Leave both as they are.

`blood check`, `blood test` and `blood pkg ...` work in this folder as in any Blood package.

## Interface, implementation and entry point are separate files

- `counter.blood` holds the service with `@derive(golem.Actor)` and the types of its values. It is all that a caller needs, also another actor that calls this one.
- `live.blood` holds the layer `Counter.Live`, which implements the service. Its `needs` lists what it uses, such as `std.Log` or `std.sys.Fs`.
- `main.blood` holds `App`, which routes each call to the right actor, and `dispatch`, which provides the layers. Every actor of the component has an entry in both.

The split is a convention of the template, not a rule of Blood: all files of `src/` form one package.

## `golem.yaml` describes the application

```yaml
manifestVersion: 1.6.0
app: my-shop

includes: ["golem.d/*.yaml"]

environments:
  local:
    server: local
  cloud:
    server: cloud

componentTemplates:
  blood:
    build:
      - command: blood run "{{ appRootDir }}/.golem-blood.blood" -- build . "{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"
        sources: [src, package.blood, package.lock]
        targets: ["{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"]
    componentWasm: "{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"
  blood-log-processor:  # for a package with a `golem.LogProcessor`
    build:
      - command: blood run "{{ appRootDir }}/.golem-blood.blood" -- build . "{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm" log-processor
        sources: [src, package.blood, package.lock]
        targets: ["{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"]
    componentWasm: "{{ golemTempDir }}/blood/{{ componentName | to_snake_case }}.wasm"

components:
  my-shop:main:
    dir: .
    templates: blood

agents:
  Counter: {}

httpApi:
  deployments:
    local:
      - subdomain: my-shop  # my-shop.localhost:9006
        agents:
          Counter: {}
```

- `componentTemplates` say how a Blood package becomes a component. `blood` is for actors, Golem functions and middleware; `blood-log-processor` for a package with a `golem.LogProcessor`. A component picks one with `templates:`. Changing the templates is rarely needed.
- `components` lists the packages, by folder. The name `my-shop:main` is Golem's; it has nothing to do with the Blood package name.
- `agents` holds settings per actor type: env vars, initial files, plugins, configuration. The key is the Blood service name.
- `httpApi` and `mcp` publish actors on a domain, per environment.
- `includes` merges every `golem.d/*.yaml`. It also keeps Golem from reading the manifests inside packages that Blood fetched into `.blood/`.

## More components are more packages

`blood run .golem-blood.blood -- component billing billing` adds a second package in `billing/`, with its own `package.blood` and the same SDK release:

```text
my-shop/
├── golem.yaml
├── package.blood          my-shop:main (dir: .)
├── src/
└── billing/
    ├── package.blood      my-shop:billing (dir: billing)
    ├── package.lock
    └── src/
```

The program prints the entries for `golem.yaml`; add them yourself. The first package does not include `billing/`, because that folder has a `package.blood` of its own. Actor type names must differ across components, so the new actor is called `BillingCounter`.

## Generated folders stay out of Git

- `.blood/` holds the packages that Blood fetched, among them the SDK, and compiler caches.
- `golem-temp/` holds the built components (`golem-temp/blood/my_shop_main.wasm`), metadata, and what `golem repl` installs. `golem clean` deletes it.

::: warning `golem repl` and `blood test`
`golem repl` installs Node packages into `golem-temp/repl/ts`. With `dir: .` that folder lies inside the Blood package, and `blood check` and `blood test` then fail with `is a symbolic link, and a load reads only a package's own regular files`. Delete `golem-temp/repl`, or add `src: "src"` to `package.blood` so that Blood reads only `src`.
:::

## Upgrading the SDK

`blood run .golem-blood.blood -- update v0.2.0` changes the tag of `golem` (and of `golem.sql` and `golem.http`, if added) in every package, locks them again, renews the skills and replaces `./golem-blood` with the copy of the new release.

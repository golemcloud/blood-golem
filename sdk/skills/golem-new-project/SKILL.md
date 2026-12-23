---
name: golem-new-project
description: "Creates a new Golem application in Blood with the program .golem-blood.blood. Use when the user wants to start, scaffold or set up a new Golem project, app or actor (agent) from scratch in Blood, or asks how a fresh application looks."
---

# Creating a Golem application in Blood

`golem new` has no Blood template. Do not run it for a Blood application, and do not create `Cargo.toml`, `package.json` or other files of another language. A Blood application starts from the program `.golem-blood.blood`, which `blood run` starts:

```shell
curl -fsSLO https://raw.githubusercontent.com/golemcloud/blood-golem/main/sdk/.golem-blood.blood
blood run .golem-blood.blood -- new my-shop
```

Inside an existing application the program is `.golem-blood.blood` next to `golem.yaml`; it can start another application too: `blood run .golem-blood.blood -- new ../other-app`.

`new DIR` needs `blood` on the `PATH` and refuses a folder that has a `golem.yaml` already. The folder name becomes the application name (`app:` in `golem.yaml`); the Blood package name is the same with `-` replaced by `_` (`my-shop` gives the package and namespace `my_shop`).

## What `new` writes

- `package.blood` and `package.lock`: the Blood package, with the SDK `golem` from Git and the test dependency `verify`.
- `src/counter.blood`, `src/live.blood`, `src/main.blood` and two `*_tests.blood`: one actor, `Counter`, with the HTTP mount `/counters/{name}`.
- `golem.yaml`: the environments `local` and `cloud`, the component templates `blood` and `blood-log-processor`, the component `<app>:main` with `dir: .`, the actor `Counter` and an HTTP deployment on the subdomain `<app>` (`my-shop.localhost:9006`).
- `.golem-blood.blood`: a copy of the program. `golem build` runs it, so keep it in version control. Its name starts with a dot so that `blood check` and `blood test` leave it out.
- `AGENTS.md`, `.gitignore` (`.blood/` and `golem-temp/`), and the skills in `.agents/skills` with a link `.claude/skills`. A coding agent may need a restart to see new skills.

## First steps

```shell
cd my-shop
blood run .golem-blood.blood -- doctor   # which tools are missing
blood test                    # unit tests, no Golem needed
golem server run &            # a local Golem, if none runs yet; wait for "server is ready" in its output
golem deploy --yes
golem actor invoke 'Counter("first")' add 2
```

The answer is `{ ok: 2 }`, because `add` can fail with `TooBig`.

## Next

- Rename `Counter` before adding real code: the service name is the actor type name, and it also appears under `agents:` and `httpApi` in `golem.yaml`.
- Load `golem-add-component` for a second component, `golem-add-blood-package` for libraries, and `golem-build` or `golem-deploy` for the details of those steps.
- Run `blood guide` before writing Blood. The language is new; do not guess its syntax.

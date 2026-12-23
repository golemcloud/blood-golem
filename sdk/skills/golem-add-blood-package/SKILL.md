---
name: golem-add-blood-package
description: "Adds a Blood package (library, dependency) to a Blood Golem component with blood pkg add or blood run .golem-blood.blood -- add sql|http, and tells which packages work inside Golem. Use when the user asks to add a library or dependency, use one of Blood's packages such as csv, semver, decimal or yaml, talk to a database, or make HTTP requests with Blood's client."
---

# Adding a Blood package

Run the commands in the folder of the component's `package.blood` (the application root for `dir: .`).

```shell
blood pkg add semver
golem build --yes          # the real test: does it build for WebAssembly?
```

`blood pkg add` writes the `Dep` into `package.blood` and pins it in `package.lock`. Commit both. `blood map semver --sig` lists what the package offers.

## Which packages work in a component

A component is WebAssembly, and its host is Golem, not an operating system.

- **Pure Blood packages work.** `semver` (`semver.VersionReq.matches`), `csv`, `decimal`, `toml`, `yaml`, `md`, `fuzzy` and `cache` add without questions; `semver` was deployed and called on Golem 1.6.5.
- **Packages that ask for capabilities** stop with `authority approval required (no files modified)` and print the flags, for example `--caps Clock` for `schedule`, `--caps Fs` for `time`, `--caps Clock,Fs,Stdio` for `bsqlite`. Add them as printed: `blood pkg add schedule --caps Clock`. In a component, `golem.Machine` from `src/main.blood` serves `Clock`, `Env`, `Fs`, `Log`, `Random` and `Stdio` through Golem. `Net`, `Process` and `Scheduler` have no Golem provider; the HTTP client is the exception below.
- **Packages that link C libraries do not work.** `secp256k1` asks for `--allow-ffi` (`ffi (0 c_sources, 2 libs)`). `blood check` passes, but `golem build` fails in `wasm-ld` with `undefined symbol: secp256k1_context_create`. Prefer a pure Blood package; there is no way to bring the C library into the component.

## Packages the SDK brings

```shell
blood run .golem-blood.blood -- add sql      # golem.sql: Postgres, MySQL and Ignite through Golem
blood run .golem-blood.blood -- add http     # golem.http: Blood's `http` client, carried by Golem
```

Both add Blood's package (`sql` or `http`) and the matching SDK package from the same SDK release as `golem`. `add http` also writes the `grants` that Blood's `http` needs into `package.blood`. Load the Blood skills for databases and HTTP requests to use them.

## Gotchas

- Blood's `regex` package cannot be used with this SDK: every build fails with `external package 'regex' collides with item 'golem.param.regex'`. Remove it with `blood pkg remove regex`.
- After `blood run .golem-blood.blood -- add http`, `blood pkg add schedule --caps Clock` fails with `exceeds its package.blood edge`: `http` reaches `schedule` already through the grants that `add http` wrote.
- A package must not be in `deps` and `test_deps` at once. Test-only packages, such as `verify`, go to `blood pkg add NAME --test`.
- `blood run .golem-blood.blood -- update TAG` moves `golem`, `golem.sql` and `golem.http` together; do not change their tags by hand.
- Other packages of a Git repository: `blood pkg add github:owner/repo@v1.0.0`, with `--path` for a folder in it.

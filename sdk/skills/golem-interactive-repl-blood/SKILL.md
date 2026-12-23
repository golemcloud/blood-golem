---
name: golem-interactive-repl-blood
description: "Calls deployed Blood actors (agents) interactively or from a script with golem repl, which is a TypeScript REPL. Use when asked to try actors by hand, explore them interactively, open a REPL or shell for actors, or run a quick test script against deployed actors."
---

# The REPL for Blood actors

There is no Blood REPL. `golem repl` starts a TypeScript REPL, and it works with Blood components: Golem generates a TypeScript client for every actor type of the component and puts the classes into the global scope.

```shell
golem repl                       # the component of the current folder
golem repl my-shop:billing       # another component of the application
```

It needs Node.js and npm: the first start runs `npm install` in `golem-temp/repl/ts`. It also builds the component and generates the clients before it starts.

## Calling actors

```typescript
const shelf = await Shelf.get("repl-pantry")
await shelf.put({ name: "tea", count: 2, keep: { tag: "Dry" }, note: undefined })
await shelf.items()
```

The values follow the generated TypeScript types:

- `u64` and `i64` are `bigint`: `await counter.add(3n)` returns `{ ok: 3n }`.
- A method with `fails { E }` returns `{ ok: v }` or `{ err: e }`; it does not throw.
- An enum case is `{ tag: "Dry" }`, a case with fields `{ tag: "Frozen", val: { below: -18 } }`. Note `val` here, while the command line writes `value`.
- `Option<T>` is `T | undefined`.

The actor's log lines appear while a call runs; `--disable-stream` turns that off.

## Scripts

```shell
golem repl --script-file check.ts --yes
golem repl my-shop:main --script 'const c = await Counter.get("repl"); console.log(await c.add(3n))'
```

A script sees the same classes. Print with `console.log`.

## Gotcha: `blood test` after the REPL

The REPL leaves `golem-temp/repl/ts/node_modules`, with symbolic links, inside the Blood package of a component with `dir: .`. Then `blood check` and `blood test` fail with `golem-temp/repl/ts/node_modules/...: is a symbolic link, and a load reads only a package's own regular files`. Delete `golem-temp/repl` afterwards, or add `src: "src"` to `package.blood` once, so that Blood reads only `src`.

For calls from the shell, `golem actor invoke` (load `golem-invoke-agent-blood`) is often quicker.

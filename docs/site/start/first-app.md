# Your first application

`golem-blood new` gives you an application with one working actor, a counter. This page runs it on a local Golem, calls it from the command line and over HTTP, and then replaces it with an actor of your own.

The commands need the [tools](./install.md#the-tools), and a local Golem: run `golem server run` in another terminal, and wait until it says that it is ready.

```shell
curl -fsSLO https://raw.githubusercontent.com/golemcloud/blood-golem/main/sdk/.golem-blood.blood
blood run .golem-blood.blood -- new my-shop
cd my-shop
blood test
golem deploy --yes
golem actor invoke 'Counter("first")' add 2
```

The last command prints, after some progress lines:

```text
Invocation result in fallback TypeScript syntax:
{ ok: 2 }
```

## The tests run without Golem

`blood test` compiles the package natively and runs the tests in `src/*_tests.blood`:

```text
ok listed=0 picked=2 executed=2 passed=2 failed=0 skipped=0 refused=0
```

One test calls the counter's methods directly; the other asks the SDK whether Golem would take the component. See [Testing](./testing.md).

## Deploying builds and uploads the component

`golem deploy --yes` builds the package into a WebAssembly component (the first time also downloads two tools), uploads it to the server of the environment `local`, and publishes the HTTP routes on `my-shop.localhost:9006`. Without `--yes`, it stops at a question.

## Calling the actor

An actor is addressed by its type and the arguments of its constructor: `Counter("first")` is the counter called `first`. Golem creates it on the first call and keeps its state from then on.

```shell
golem actor invoke 'Counter("first")' add 2000    # { error: { limit: 1000 } }
golem actor invoke 'Counter("first")' total       # 2
golem actor get 'Counter("first")'                # status, revision, ...
```

`add` can fail with `TooBig`, so its result is `{ ok: .. }` or `{ error: .. }`. The CLI shows values in TypeScript syntax, because Golem has no Blood syntax; arguments take the same syntax. [Deploy and update](./deploy-and-update.md#calling-actors) lists it.

The same actor over HTTP:

```shell
curl -X POST http://my-shop.localhost:9006/counters/first/add \
  -H 'content-type: application/json' -d '{"by": "3"}'
curl http://my-shop.localhost:9006/counters/first/total
```

`u64` values are strings in JSON (`"3"`), so that large numbers survive JavaScript clients.

## An actor of your own

New to Blood? [Blood in ten terms](./blood-in-ten-terms.md) explains the words this code uses, such as service, layer and `fails`.

An actor is a Blood service with `@derive(golem.Actor)`, and a layer that implements it. Here is a shelf in a pantry. The types of its values derive `golem.Schema`, so Golem can check and show them:

<!-- snippet: docs/snippets/cli/src/shelf.blood#types -->
```blood
/// How an item has to be kept.
@derive(golem.Schema, std.Json, Eq, Show)
pub enum Keep {
    Dry,
    Cold,
    /// In a freezer, below this many degrees Celsius.
    Frozen { below: i32 },
}

/// One kind of item on the shelf.
@derive(golem.Schema, std.Json, Eq, Show)
pub struct Item {
    pub name: str,
    pub count: u32,
    pub keep: Keep,
    pub note: Option<str>,
}
```

The service says what the actor offers. `new` returns the state that Golem keeps; methods take it as `state`, with `mut` when they change it:

<!-- snippet: docs/snippets/cli/src/shelf.blood#agent -->
```blood
/// A shelf, named by the caller. Golem keeps what is on it.
@derive(golem.Actor)
@golem.Actor(mount: "/shelves/{name}")
pub service Shelf {
    /// Starts empty.
    fn new(name: str) -> Stock

    /// Puts items on the shelf, and returns how many of that kind there are now.
    @golem.post(path: "/put")
    fn put(mut state: Stock, item: Item) -> u32

    /// Takes `count` of `item` off the shelf, and returns how many are left.
    fn take(mut state: Stock, item: str, count: u32) -> u32 fails { Short }

    /// Adds `each` to every item in `names`, and returns the number of items on the shelf.
    fn restock(mut state: Stock, names: Vec<str>, each: u32) -> u32

    /// The item called `item`, if the shelf has it.
    @golem.read_only
    fn find(state: Stock, item: str) -> Option<Item>

    /// Everything on the shelf.
    @golem.read_only
    @golem.get(path: "/items")
    fn items(state: Stock) -> Vec<Item>

    /// The district from the environment variable `SHELF_DISTRICT`.
    @golem.read_only
    fn district(state: Stock) -> Option<str>

    /// The house rules, from a file that `golem.yaml` puts into every shelf.
    @golem.read_only
    fn rules(state: Stock) -> str fails { Broken }

    /// Counts the items slowly: waits `seconds`, then returns how many items there are.
    fn inventory(mut cx: golem.Cx<Stock>, seconds: u32) -> u32 fails { golem.Cancelled }

    /// Writes a label into `/shelf/labels.txt`, and returns all labels.
    fn label(mut state: Stock, text: str) -> Vec<str> fails { Broken }
}
```

The layer `Shelf.Live` implements it. Its `needs` lists what it uses: here the log, environment variables and files, which `golem.Machine` connects to Golem. The start of it:

<!-- snippet: docs/snippets/cli/src/live.blood#layer -->
```blood
pub layer Shelf.Live: Shelf needs { golem.Api, std.Log, std.sys.Env, std.sys.Fs } {
    fn new(name: str) -> Stock { Stock { items: [] } }

    fn put(mut state: Stock, item: Item) -> u32 {
        std.Log.info("put", [.Str("item", item.name), .Uint("count", item.count.to_u64())])
        if position(state, item.name) is .Some(i) {
            state.items[i].count = state.items[i].count + item.count
            return state.items[i].count
        }
        state.items.push(item.clone())
        item.count
    }
```

## Registering the actor

`src/main.blood` puts the actors into the component. Each actor appears three times: in `needs` of `App`, as a `serve` call, and with its layer in the last `provide`:

<!-- snippet: docs/snippets/cli/src/main.blood#main -->
```blood
/// The entry point of the component. For another actor, add it to `needs` and `serve` of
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

::: warning A forgotten serve call compiles
Without the `serve` line the component builds, but Golem never hears of the actor. As soon as `golem.yaml` names it, which is the next step, `golem deploy` stops with `Manifest declares an agent that is not exported by any component`.
:::

Then name the actor in `golem.yaml`, under `agents:` and in the HTTP deployment, in place of `Counter`:

```yaml
agents:
  Shelf: {}

httpApi:
  deployments:
    local:
      - subdomain: my-shop
        agents:
          Shelf: {}
```

The tests in `src/counter_tests.blood` and `src/main_tests.blood` still name `Counter`, so replace them with tests of the new actor. [Testing](./testing.md) shows how.

Deploy and call it:

```shell
golem deploy --yes
golem actor invoke 'Shelf("pantry")' put '{ name: "tea", count: 3, keep: { tag: "Dry" }, note: undefined }'
golem actor invoke 'Shelf("pantry")' take '"tea"' 1                     # { ok: 2 }
curl http://my-shop.localhost:9006/shelves/pantry/items
```

Next: [what is where in an application](./project-layout.md), and [testing](./testing.md).

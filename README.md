# Blood SDK for Golem

![A stone golem covered in blood, next to the logos of Golem and Blood](docs/site/public/blood-golem.jpg)

Write durable actors for [Golem](https://golem.cloud) in [Blood](https://blood-lang.org). An actor keeps its state and its place in the code through crashes and restarts, and the compiler checks what it may fail with, what it may wait for, and what it has to close.

**[Read the documentation](https://golemcloud.github.io/blood-golem/)**: [install the tools](https://golemcloud.github.io/blood-golem/start/install.html), write [your first application](https://golemcloud.github.io/blood-golem/start/first-app.html), or look up a feature.

## What Golem does for your code

Golem runs WebAssembly, on your machine with one binary, on your own servers, or on [Golem Cloud](https://golem.cloud/cloud/). An application has two building blocks. An **actor** is an object with methods, private memory and files of its own, and it keeps them between calls. A **function** is stateless, like a command on a command line, and every call of it gets a fresh sandbox. Older texts about Golem call them agents and tools, and `golem.yaml` still has the keys `agents` and `tools`.

- **[Durable execution](https://learn.golem.cloud/v1.6/concepts/durable-execution).** Golem records what an actor does with the outside world. After a crash it rebuilds the actor on another server, and the method goes on where it stopped, with its local variables, without repeating finished work. You write no checkpoints.
- **[Scale to zero](https://learn.golem.cloud/v1.6/concepts/agent-lifecycle).** An actor that is idle, or waits weeks for an approval, is unloaded and uses no CPU and no memory, only storage. The next call or the awaited event brings it back.
- **[A sandbox with permissions](https://learn.golem.cloud/v1.6/concepts/permissions).** Golem checks every connection, file, secret and call against the permission cards of the actor, whoever wrote the code. The default card is broad, so declare your own before you run code that you do not trust.
- **Less infrastructure.** Calls to a busy actor wait in its queue, scheduled calls survive restarts, and [cached answers](https://learn.golem.cloud/v1.6/develop/read-only-methods) come back without waking the actor. Many applications then need no message broker, scheduler, worker pool or cache of their own.
- **[Calls between actors](https://learn.golem.cloud/v1.6/concepts/communication) are typed and run exactly once,** also when the other actor is written in another language.
- **A history you can read.** Every call and its result is in the log of the actor. You can search it, go back to an earlier point, or fork the actor from there.

## An actor in Blood

Here is an order that waits up to three days for its payment. This is all a caller needs to know:

<!-- snippet: docs/snippets/readme/src/order.blood#agent -->
```blood
/// How many pieces somebody can order at once. Golem refuses other numbers.
pub type Pieces = u32 where self >= 1 && self <= 100

pub struct State { items: Vec<str> }

@derive(golem.Schema)
pub enum Refused { Empty, NotPaidInTime, NoPayments }

@derive(golem.Schema)
pub struct Receipt { pub entries: u64 }

/// One order. Golem keeps it for as long as it takes, through crashes and updates.
@derive(golem.Actor)
@golem.Actor(mount: "/orders/{id}")
pub service Order {
    fn new(id: str) -> State

    /// Puts something into the order, and returns how many entries it has.
    @golem.post(path: "/items")
    fn add(mut state: State, item: str, pieces: Pieces) -> u64

    /// Asks for the payment, and waits up to three days for it.
    @golem.post(path: "/checkout")
    fn checkout(mut cx: golem.Cx<State>) -> Receipt fails { Refused, golem.Cancelled }
}
```

And this is how it works:

<!-- snippet: docs/snippets/readme/src/live.blood#layer -->
```blood
pub layer Order.Live: Order needs { golem.Api } {
    fn new(id: str) -> State { State { items: [] } }

    fn add(mut state: State, item: str, pieces: Pieces) -> u64 {
        let count: u32 = pieces
        state.items.push("$count x $item")
        state.items.len()
    }

    fn checkout(mut cx: golem.Cx<State>) -> Receipt fails { Refused, golem.Cancelled } {
        let entries = cx.with_state { mut s => s.items.len() }
        if entries == 0 { fail Refused.Empty }

        // The payment service calls this address once the money has arrived.
        let hook = golem.Webhook.new() catch { _ => fail Refused.NoPayments }
        defer golem.Webhook.close(move hook)
        request_payment(mut cx.io, hook.url())?

        // Golem unloads the actor while it waits. A crash changes nothing.
        let payment = hook.start()
        defer golem.PromiseWait.close(move payment)
        let deadline = golem.Timer.after(std.time.seconds(3 * 24 * 60 * 60))
        defer golem.Timer.close(move deadline)

        match cx.io.any([payment.op(), deadline.op()])? {
            0 => Receipt { entries }
            _ => fail Refused.NotPaidInTime
        }
    }
}
```

`POST /orders/o-1/checkout` answers when the payment service has called the webhook. The actor can crash in between: Golem replays what it did, and the caller still gets the receipt.

## Start an application

You need [Golem](https://golem.cloud) 1.6.6, [Blood](https://github.com/anomalyco/blood#get-started) 0.0.19, Clang 19 or later with `wasm-ld`, and `curl`. [Install](https://golemcloud.github.io/blood-golem/start/install.html) has the commands.

```sh
curl -fsSLO https://raw.githubusercontent.com/golemcloud/blood-golem/main/sdk/.golem-blood.blood
blood run .golem-blood.blood -- new my-shop && cd my-shop

blood run .golem-blood.blood -- doctor   # which tools are missing
blood test                  # tests without a server
golem server run            # a local Golem: use another terminal, and wait until it is ready
golem deploy --yes
golem actor invoke 'Counter("first")' add 2
curl http://my-shop.localhost:9006/counters/first/total
```

The application has its own copy of the program `.golem-blood.blood`, which `blood run` starts. It builds with the version of the SDK that `package.lock` names, adds components, databases and Blood's HTTP client, and moves to newer releases. It also installs skills for coding agents.

## What Blood brings to actors

### Types become limits that Golem checks

`Pieces` above is a number from 1 to 100. Golem puts the limits into the actor's schema and refuses `101` before your code runs. The same works for lengths, patterns, units, languages and media types.

### The compiler finds what you forgot to close

Clients, streams, promises and calls are linear values. Without the line `defer golem.PromiseWait.close(move payment)` the order above does not compile:

```text
rejected linear_not_consumed: linear value `payment` must be consumed before scope exit
```

### Failures and cancellation are in the signature

`fails { Refused, golem.Cancelled }` is everything that the method can answer instead of a receipt. A caller in another actor gets `Refused` as a type to match on, next to the failures of the call itself, and a method that waits has to say that it can be cancelled.

### Tests need no server

An actor is an ordinary Blood service, so `blood test` runs its logic in milliseconds:

<!-- snippet: docs/snippets/readme/src/order_tests.blood#test -->
```blood
test "an order counts its entries" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { Order.Live } {
            let state = Order.new("o-1")

            assert Order.add(mut state, "lamp", 2) == 1
            assert Order.add(mut state, "chair", 4) == 2
            assert state.items == ["2 x lamp", "4 x chair"]
        }
    }
}
```

### Blood libraries run unchanged

`golem.Machine` implements Blood's own interfaces for logs, files, environment, clock and random numbers on top of Golem. `golem.sql` does the same for databases, and `golem.http` for HTTP clients. A library that was written for `std.Log`, `sql.Db` or `http.Client` works in an actor, and Golem records what it does.

## What it covers

The SDK covers what Golem's official SDKs do, apart from embedded databases and the AI libraries: HTTP endpoints and routers, actor and durable streams, Golem functions and their middleware, sagas, retry policies, promises and webhooks, schedules, secrets, quotas, permission cards, files, key-value and blob storage, Postgres, MySQL and Ignite, WebSockets, tracing, snapshots and updates, reflection, and log processor plugins.

It is young, and so are the things below it: Blood is an early pre-alpha version. The [compatibility page](https://golemcloud.github.io/blood-golem/reference/compatibility.html) lists the versions and the known limits, and [What is temporary](https://golemcloud.github.io/blood-golem/reference/temporary-parts.html) explains the workarounds that we want to get rid of.

## Work on the SDK

| Folder | What it holds |
| --- | --- |
| `sdk` | The package `golem`, the program `.golem-blood.blood`, the template of a new application, and the skills |
| `sdk-sql`, `sdk-http` | Golem behind Blood's own `sql.Db` and `http.Client` |
| `examples` | Actors that use every feature. The live tests run them |
| `docs` | The website, and the compiled code that it quotes |
| `tests` | Tests against a local Golem server |
| `tools` | Programs for the repository |

```sh
blood pkg fetch                              # once after cloning
blood test sdk                               # unit and property tests
blood run tools.refused.main                 # code that the compiler has to refuse
blood run tools.snippets.main -- --check     # the code in this file and on the website
```

[tests/README.md](tests/README.md) tells how to run every example on a real server. The bindings in `sdk/bindings` come from the Blood generator in a [fork of wit-bindgen](https://github.com/golemcloud/wit-bindgen). Do not edit them by hand.

## License

[Apache License 2.0](LICENSE).

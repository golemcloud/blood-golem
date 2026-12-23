---
layout: page
sidebar: false
aside: false
title: Durable Golem agents in Blood
---

<div class="home vp-doc">

<div class="lede">

# Durable Golem agents, written in <em>Blood</em>

<p class="sentence"><code>golem</code> is the SDK for writing Golem 1.6 agents in the Blood language: you describe an agent as a Blood service, and Golem keeps it running, with its state, through crashes, restarts and updates.</p>

<div class="actions">
  <a class="primary" href="./start/install.html">Install</a>
  <a href="./start/first-app.html">Write a first agent</a>
  <a href="./reference/how-it-works.html">How it works</a>
</div>

</div>

<div class="pair">

<div>

<p class="label">examples/counter/src/counter.blood</p>

<!-- snippet: examples/counter/src/counter.blood#home-agent -->
```blood
/// Counts, and remembers why.
@derive(golem.Agent)
@golem.Agent(name: "Counter", snapshot: "every 3", mount: "/counters/{name}")
pub service Counter {
    /// Starts at zero.
    fn new(name: str) -> State

    /// Adds to the total.
    @golem.prompt(text: "Increase the counter")
    @golem.post(path: "/add")
    fn add(mut state: State, by: u64) -> u64 fails { TooBig }

    /// The sum of all steps.
    @golem.read_only
    @golem.get(path: "/total")
    fn total(state: State) -> u64
}
```

</div>

<div>

<p class="label">after golem deploy</p>

```console
$ golem agent invoke 'Counter("tea")' add 40
Invocation result in fallback TypeScript syntax:
{ ok: 40 }

$ curl -X POST counter.localhost:9006/counters/tea/add \
    -H 'content-type: application/json' -d '{"by": "2"}'
"42"

$ curl counter.localhost:9006/counters/tea/total
"42"

$ curl -X POST counter.localhost:9006/counters/tea/add \
    -H 'content-type: application/json' -d '{"by": "5000"}'
{"limit":"1000"}
```

<p class="note">Each name is its own agent with its own state. Golem records every call, so <code>Counter("tea")</code> still holds 42 after the server restarts. The last call fails with the typed error <code>TooBig</code> and HTTP status 500. Golem's JSON writes a <code>u64</code> as a string.</p>

</div>

</div>

<div class="traits">

<h2 class="traits-title">What is different in Blood</h2>

<div class="trait">
<div class="why">

### An agent is a service, its code is a layer

The service says what the agent offers, and a layer says how it does it. The component provides the layers, much as a program provides its services to a library. Golem's runtime, the agents and Blood's own services are all layers in one list.

</div>
<div class="code">

<!-- snippet: examples/counter/src/live.blood#home-layer -->
```blood
pub layer Counter.Live: Counter needs { golem.Api } {
    // A method that takes `mut state` runs from start to end without a pause,
    // so it can change the state directly.
    fn add(mut state: State, by: u64) -> u64 fails { TooBig } {
        if by > MAX_STEP { fail TooBig { limit: MAX_STEP } }

        state.total = state.total + by
        state.log.push("+${by}")
        state.total
    }
}
```

</div>
</div>

<div class="trait">
<div class="why">

### Failures and cancellation are in the types

Each failure in `fails` reaches the caller with its own type: another agent gets `TooBig` back, the command line shows `{ error: { limit: 1000 } }`. A method that can wait takes a `golem.Cx` instead of the state, and it must list `golem.Cancelled`, or the derive refuses it:

```text
fan_out: a method that can wait can be cancelled: add `fails { golem.Cancelled }`
```

</div>
<div class="code">

<!-- snippet: examples/counter/src/counter.blood#home-fails -->
```blood
/// Adds to two other counters at the same time, and sums their totals.
fn fan_out(
    mut cx: golem.Cx<State>,
    by: u64,
) -> u64 fails { golem.Cancelled, golem.RemoteError, TooBig }
```

</div>
</div>

<div class="trait">
<div class="why">

### Refined types become limits of the input

A Blood type with a `where` rule becomes part of the agent's interface. Golem checks the rules it can express before the method runs, and the SDK checks the rest:

```text
$ golem agent invoke 'Parcels("site")' pack 4 130
error: ... numeric value at .field("off") is out of range (above maximum 100)

$ golem agent invoke 'Parcels("site")' pack 3 30
Invalid input: expected boxes: Pairs (self % 2 == 0 && self <= 1000)
```

</div>
<div class="code">

<!-- snippet: examples/features/src/parcels.blood#home-refined -->
```blood
/// How much is taken off, in percent.
pub type Percent = u8 where self <= 100;

/// Boxes are packed in pairs. Golem has no words for this rule, so it is the
/// agent that refuses odd numbers.
pub type Pairs = u32 where self % 2 == 0 && self <= 1000;

pub service Parcels {
    fn pack(office: str, boxes: Pairs, off: Percent) -> u32
}
```

</div>
</div>

<div class="trait">
<div class="why">

### The compiler makes you close what you open

Clients of other agents, calls in flight, HTTP responses, streams, quotas and permission cards are linear values. Leave out one `defer ... close` and the program does not compile:

```text
rejected linear_not_consumed: linear value `b` must be consumed before scope exit
  hint: consume `b` on every exit path (e.g. `close(move b)` or return it)
```

</div>
<div class="code">

<!-- snippet: examples/counter/src/live.blood#home-handles -->
```blood
// A client is a handle: whoever opens it closes it.
let a = Counter.Client.new("${me}-a")?
defer Counter.Client.close(move a)
let b = Counter.Client.new("${me}-b")?
defer Counter.Client.close(move b)

// `start` sends the call and returns at once, so these two run together.
let pa = a.add_call(by).start()
defer golem.Pending.close(move pa)
let pb = b.add_call(by * 2).start()
defer golem.Pending.close(move pb)
```

</div>
</div>

<div class="trait">
<div class="why">

### Blood's libraries run unchanged

Code written for `std.Log`, `std.sys.Fs`, `sql.Db` or `http.Client` knows nothing about Golem. The SDK provides these services on Golem's host: `golem.Machine` gives logs, files, environment, time and randomness, `golem.http.Live` gives Blood's HTTP client, and `golem.sql.PostgresDb` gives the `sql` package a database. Blood's `otel` exporter runs this way, too.

</div>
<div class="code">

<!-- snippet: examples/databases/src/shop.blood#home-sql -->
```blood
fn try_one(name: str) needs { sql.Db } fails { sql.Error } {
    sql.savepoint() {
        let _ = sql"insert into blood_sales select id, 1 from blood_goods where name = ${name}".exec()?
        // The check of the table refuses a stock below 0.
        let _ = sql"update blood_goods set stock = stock - 1 where name = ${name}".exec()?
    }?
}
```

<!-- snippet: examples/libraries/src/main.blood#home-layers -->
```blood
provide {
    golem.Machine,
    // The test server has no certificate.
    golem.http.Live(golem.http.Config { allow_http: true }),
    libraries.Traveler.Live,
    App,
} {
    golem.entry.dispatch(export, state, args)
}
```

</div>
</div>

<div class="trait">
<div class="why">

### Unit tests need no server

`blood test` runs an agent's logic on your machine. Stand-ins for the host let the code compile, and a call that would reach Golem stops the test with a message, so you test the logic here and the rest on a server.

```text
$ blood test
ok listed=0 picked=4 executed=4 passed=4 failed=0 skipped=0 refused=0
```

</div>
<div class="code">

<!-- snippet: examples/counter/src/counter_tests.blood#home-test -->
```blood
test "a counter adds, and refuses large steps" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { Counter.Live } {
            let state = Counter.new("a")
            assert Counter.add(mut state, 3)? == 3
            assert Counter.add(mut state, 1000)? == 1003

            let limit = try { Counter.add(mut state, 1001)?; 0 } catch { TooBig { limit } => limit }
            assert limit == 1000
            assert state.total == 1003
        }
    }
}
```

</div>
</div>

</div>

<div class="onward">

## Where to go next

<ul class="roads">
  <li><a href="./start/install.html">Install</a><span>Blood, Golem, Clang and the script <code>golem-blood</code>.</span></li>
  <li><a href="./start/first-app.html">A first application</a><span>From <code>golem-blood new</code> to a deployed counter.</span></li>
  <li><a href="./agents/define.html">Agents</a><span>Services, state, values, and calls between agents.</span></li>
  <li><a href="./reliability/durability.html">Reliability</a><span>Durable steps, sagas, retries, and waiting for people.</span></li>
  <li><a href="./web/endpoints.html">The web</a><span>Endpoints, routers, the HTTP client, webhooks and WebSockets.</span></li>
  <li><a href="./reference/compatibility.html">Compatibility</a><span>Versions, the features of Golem, and what does not work yet.</span></li>
</ul>

</div>

</div>

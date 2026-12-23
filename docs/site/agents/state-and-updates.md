# State and updates

Golem keeps an agent's state for you: it records every call in the agent's log and replays the log when the agent has to start again. Snapshots let it start from a saved state instead, and they carry the state to a new revision of the component.

## The state is a value

The state is whatever `new` returns. Methods receive it as their first parameter:

<!-- snippet: docs/snippets/agents/src/cart_live.blood#layer -->
```blood
pub layer Cart.Live: Cart needs { golem.Api } {
    fn new(owner: str) -> CartState {
        CartState { owner: owner.clone(), lines: [], paid: false }
    }

    // `mut state` runs from start to end without a pause, so it changes the
    // state directly.
    fn add(mut state: CartState, sku: str, quantity: u32, cents: u64) -> u32 fails { Refused } {
        if state.paid { fail Refused.AlreadyPaid }
        if quantity > MOST_PIECES { fail Refused.TooMany { most: MOST_PIECES } }

        state.lines.push(Line { sku: sku.clone(), quantity, cents })
        state.lines.len().to_u32()
    }

    fn lines(state: CartState) -> Vec<Line> { state.lines.clone() }

    fn total(state: CartState) -> u64 { sum_of(state.lines) }

    fn pay(mut state: CartState) -> u64 fails { Empty, Refused } {
        if state.paid { fail Refused.AlreadyPaid }
        if state.lines.is_empty() { fail Empty {} }

        state.paid = true
        sum_of(state.lines)
    }

    // A method that waits takes `golem.Cx` instead of the state, and reaches the
    // state only inside `with_state`. Golem 1.6 holds the other calls to this
    // cart back until the method ends; Golem 2.0 will let them run during the
    // wait, and then this code stays right.
    fn expire(mut cx: golem.Cx<CartState>, seconds: u32) -> bool fails { golem.Cancelled } {
        golem.sleep(mut cx.io, std.time.seconds(seconds.to_i64()))?

        cx.with_state { mut s =>
            if s.paid {
                false
            } else {
                s.lines.clear()
                true
            }
        }
    }
}
```

A method with `mut state` changes the state directly. The state needs no traits unless the agent takes snapshots. A method that changes the state and then fails with a declared failure keeps the change, so check first and change afterwards, as `add` does.

## Waiting methods reach the state through `with_state`

A method with `mut cx: golem.Cx<S>` may wait. It reads and changes the state only inside `cx.with_state { mut s => .. }`, and the closure cannot wait. `cx.give_state` does the same and also moves a handle in.

Golem 1.6 runs the calls of one agent one after another, so while `expire` sleeps, every other call to that cart waits in the queue. Measured: an `add` sent one second into a 10-second `expire` returned only after `expire` had ended. Golem 2.0 is going to run calls during such waits, and code that uses `with_state` stays right then.

::: warning Blood 0.0.19 refuses some `with_state` calls
In a layer method whose result type is exactly `str`, a direct `cx.with_state { .. }` is refused with `unsupported closure: a closure is second-class: pass a closure literal directly as a call argument`. Other result types work. Move the body into a function with `needs { golem.Api }` and call it from the method, or return a struct.
:::

<!-- snippet: docs/snippets/agents/src/drafts.blood#new-phantom -->
```blood
fn start_draft(
    mut cx: golem.Cx<u32>,
    title: str,
    text: str,
) -> str needs { golem.Api } fails { golem.Cancelled, golem.RemoteError } {
    // A new id makes a new agent, even though the title is the same.
    let options = golem.NewOptions.new().phantom(golem.new_uuid())
    let draft = Draft.Client.new_call(move options, title)?
    defer Draft.Client.close(move draft)

    // Every call that starts tells which agent it went to.
    let call = draft.write_call(text).start()
    defer golem.Pending.close(move call)
    let id = call.info().agent
    let _ = call.wait(mut cx.io)?

    cx.with_state { mut started => started = started + 1 }
    id
}
```

## Read-only methods answer from a cache

`@golem.read_only` on a method that takes `state: S` tells Golem that it changes nothing. Golem keeps its result for each input until the next call that may change the agent, and then answers without running it. A cached answer comes back at once, even while another call of the agent waits.

- `@golem.read_only(ttl: "30s")` also ends the cached result after that long; `cache: false` turns caching off.
- With `mut state` the compiler says `a read-only method takes state: S, not mut state: S`.
- A read-only method that calls another agent fails with `Read-only agent method attempted a side effect`, and the agent then refuses calls until it is reverted.
- Reading the clock, random numbers or settings in such a method makes cached answers wrong without any error.
- On a `GET` endpoint the answer has cache headers: `GET /carts/ana/total` gave `cache-control: public, no-cache` and an `etag`.

## Snapshots save the state as JSON

`@golem.Agent(snapshot: "every 5")` saves the state after every fifth call; `"every 5m"` at most every five minutes, and `"default"` leaves it to the server. With `snapshot:` alone the SDK saves the state as JSON, so it derives `std.Json`:

<!-- snippet: docs/snippets/agents/src/cart.blood#state -->
```blood
/// What a cart remembers. Golem keeps it through crashes and restarts, and
/// `std.Json` lets the SDK save it in snapshots.
@derive(std.Json)
pub struct CartState {
    pub owner: str,
    pub lines: Vec<Line>,
    pub paid: bool,
    /// Added in a later revision. A snapshot from before has no coupon, and
    /// gets the default.
    pub coupon: Option<str> = .None,
}

/// One product in the cart. It is part of the state and a result, so it
/// derives both `std.Json` and `golem.Schema`.
@derive(std.Json, golem.Schema, Eq, Show)
pub struct Line {
    pub sku: str,
    pub quantity: u32,
    /// The price of one piece, in cents.
    pub cents: u64,
}
```

Recovery then starts from the latest snapshot and replays only the calls after it. That keeps recovery fast for agents with long logs, such as [recurring tasks](./scheduling.md#an-agent-can-repeat-work-by-planning-its-next-call). The log is still written in full.

## A custom snapshot has a format of its own

`custom_snapshot: true` saves the state with its `golem.Snapshot` implementation instead. The state then needs no `std.Json`:

<!-- snippet: docs/snippets/agents/src/ledger.blood#ledger -->
```blood
/// Bookings in cents. The balance is kept as well, so that it costs nothing to read.
pub struct Book {
    pub bookings: Vec<i64>,
    pub balance: i64,
}

/// Books money in and out: `Ledger("shop")`.
@derive(golem.Agent)
@golem.Agent(custom_snapshot: true, snapshot: "every 3")
pub service Ledger {
    fn new(name: str) -> Book

    /// Books an amount, and returns the balance.
    fn book(mut state: Book, cents: i64) -> i64

    fn balance(state: Book) -> i64

    fn bookings(state: Book) -> u64
}

pub layer Ledger.Live: Ledger {
    fn new(name: str) -> Book { Book { bookings: [], balance: 0 } }

    fn book(mut state: Book, cents: i64) -> i64 {
        state.bookings.push(cents)
        state.balance = state.balance + cents
        state.balance
    }

    fn balance(state: Book) -> i64 { state.balance }

    fn bookings(state: Book) -> u64 { state.bookings.len() }
}
```

<!-- snippet: docs/snippets/agents/src/ledger.blood#snapshot -->
```blood
/// The first byte of a snapshot: the version of its format.
const BOOK_FORMAT: u8 = 1

impl golem.Snapshot for Book {
    /// A version byte, then each booking as 8 bytes, the highest first.
    fn save(state: Book) -> Vec<u8> {
        let out: Vec<u8> = [BOOK_FORMAT]
        for b in state.bookings {
            let bits = b.to_u64()
            for i in 0..8 { out.push(((bits >> ((7 - i) * 8)) & 255).to_u8()) }
        }
        out
    }

    /// Rebuilds the balance with the same sum that `book` makes.
    fn load(bytes: [u8]) -> Book fails { golem.BadValue } {
        if bytes.len() == 0 || bytes[0] != BOOK_FORMAT { fail golem.expected("a book of format 1") }
        if (bytes.len() - 1) % 8 != 0 { fail golem.expected("whole bookings") }

        let book = Book { bookings: [], balance: 0 }
        let at = 1u64
        while at < bytes.len() {
            let bits = 0u64
            for i in 0..8 { bits = (bits << 8) | bytes[at + i].to_u64() }
            book.bookings.push(bits.to_i64())
            book.balance = book.balance + bits.to_i64()
            at = at + 8
        }
        book
    }
}
```

`load` does not run `new`; it builds the whole state from the bytes, or fails with `golem.BadValue`. The SDK stores who created the agent next to the bytes, so `load` does not have to.

After `load`, Golem replays the calls after the snapshot and compares every result with the log. So the restored state has to behave exactly like the live one. A value that `load` computes differently from the live code, such as a cached sum or a count that `save` leaves out, breaks recovery, maybe long after the snapshot. The ledger rebuilds its balance with the same sum that `book` uses, and a test compares the methods of a live and a restored book:

<!-- snippet: docs/snippets/agents/src/ledger_tests.blood#snapshot-test -->
```blood
// A restored book has to answer every later call as the live one does, so the
// test compares the results of the methods, not the bytes.
test "a book from a snapshot behaves like the live one" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { Ledger.Live } {
            verify.property(seed: 7, trials: 200) { mut t =>
                let live = Ledger.new("shop")
                for _ in 0..t.pick(20) { let _ = Ledger.book(mut live, t.pick(2000).to_i64() - 1000) }

                let restored = golem.Snapshot.load<Book>(golem.Snapshot.save(live)) catch { _ => return false }
                let amount = t.pick(500).to_i64()
                Ledger.book(mut restored, amount) == Ledger.book(mut live, amount)
                    && Ledger.bookings(restored) == Ledger.bookings(live)
            }
        }
    }
}
```

`golem agent oplog 'Ledger("shop")'` shows the `SNAPSHOT` entries, and after `golem agent simulate-crash 'Ledger("shop")'` the next call still sees the balance.

## Agents move to a new revision when you update them

`golem deploy` creates a new revision of the component, but existing agents stay on the revision they run. `golem agent update` moves one:

```shell
golem agent update 'Stock("tea")' --await
golem agent update 'Cart("ana")' manual --await
```

- `automatic`, the default, replays the agent's log with the new code. It works when the new code gives the same results for the old calls. When a method's signature changed, it fails, for example with `UPDATE_REPLAY_FAILED: .. Agent method 'pack' returned a value that does not match its declared output schema`, and the agent stays where it was.
- `manual` hands a snapshot to the new code. It needs `snapshot:` or `custom_snapshot:`; without them it fails with `Shipping does not save snapshots`.

For a manual update the new revision must read old snapshots. With JSON, give each new field a default, as `coupon: Option<str> = .None` in `CartState`: the cart above moved from revision 1 to 5 with its lines. With a custom format, start the bytes with a version and keep reading the old versions.

`golem agent get '<id>'` shows the revision an agent runs. From code, `golem.update_agent(id, revision, by_snapshot)` does the same as the command; the agent that calls it needs a card that allows it, in its `initialCard` in `golem.yaml`.

## A failed call stops the agent until it is reverted

When a call fails inside Golem, by a trap, an answer outside the declared limits, or a read-only method with side effects, Golem refuses every later call with `The previous invocation failed and the agent cannot accept new invocations`. It also prints the way out:

```shell
golem agent revert 'Shipping("berlin")' --number-of-invocations 1
```

This removes the failed call from the log, and the agent goes on from the state before it. Failures declared with `fails { .. }` are ordinary answers and do not stop the agent.

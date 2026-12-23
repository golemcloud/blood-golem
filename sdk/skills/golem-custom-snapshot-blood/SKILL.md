---
name: golem-custom-snapshot-blood
description: Turns on snapshots for a Blood Golem actor (agent), as JSON with `@golem.Actor(snapshot: ..)` or in a format of its own with `custom_snapshot: true` and `impl golem.Snapshot`. Use when an actor's log grows long and recovery gets slow (recurring tasks, frequent changes), when actors must move to a new component revision by a manual update (turn snapshots on in the revision they run before that, since the old revision saves the snapshot), or when the user asks about snapshots or saving and loading state.
---

# Snapshots in Blood

Golem recovers a durable actor by replaying its log. A snapshot saves the state, so that recovery and a manual update start from there. It does not make the log shorter to write, and nothing turns the log off.

## Turning them on

`snapshot:` in `@golem.Actor(..)`:

- `"every 5"`: after every 5 calls.
- `"every 5m"`: at most every 5 minutes (`s`, `m`, `h`).
- `"default"`: the server's choice, which may be none.

Without `snapshot:` an actor takes no snapshots, and `golem actor update '<id>' manual` fails with `<Type> does not save snapshots`.

In a manual update the old revision saves the snapshot and the new one loads it. So `snapshot:` must be in the revision that the actors run now; adding it only in the new revision is too late for them. Turn snapshots on before a manual update is needed.

An actor that wrote to its files also needs filesystem snapshots on the server, or a manual update fails with `UPDATE_NEEDS_FILESYSTEM_SNAPSHOTS`. The local server takes them by default only on macOS.

## JSON, the default

With `snapshot:` alone, the state is saved as JSON, so it needs `@derive(std.Json)`:

<!-- snippet: docs/snippets/actors/src/cart.blood#state -->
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
    /// The number of the last `hold`. An older expiry finds another number.
    pub holds: u32 = 0,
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

A field added in a later revision needs a default (`= .None`), so that older snapshots still load. Then `golem actor update 'Cart("ana")' manual --await` moves the actor to the new revision with its state, if the revision it ran already took snapshots.

## A format of its own

`custom_snapshot: true` uses `impl golem.Snapshot` of the state instead. The state then needs no `std.Json`:

<!-- snippet: docs/snippets/actors/src/ledger.blood#ledger -->
```blood
/// Bookings in cents. The balance is kept as well, so that it costs nothing to read.
pub struct Book {
    pub bookings: Vec<i64>,
    pub balance: i64,
}

/// Books money in and out: `Ledger("shop")`.
@derive(golem.Actor)
@golem.Actor(custom_snapshot: true, snapshot: "every 3")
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

<!-- snippet: docs/snippets/actors/src/ledger.blood#snapshot -->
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

- `save` returns the bytes; `load` returns a whole state or fails with `golem.BadValue` (`golem.expected("..")` makes one). `load` does not run `new`. The SDK keeps the actor's creator next to the bytes, so `load` does not deal with it.
- Start with a version byte, so that a later revision can still read old snapshots.

## The restored state has to behave like the live one

After `load`, Golem replays the calls after the snapshot and compares their results with the log. A value that `load` rebuilds differently, such as a cached sum, a counter that `save` leaves out, or an order that changes, breaks recovery later. The ledger rebuilds `balance` with the same sum as `book`. Test that by behavior, with the methods, not by comparing bytes:

<!-- snippet: docs/snippets/actors/src/ledger_tests.blood#snapshot-test -->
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

## Check it live

After `golem deploy --yes` and a few calls, `golem actor oplog 'Ledger("shop")'` shows `SNAPSHOT` entries. `golem actor simulate-crash 'Ledger("shop")'` and another call show that the state came back.

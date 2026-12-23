---
name: golem-add-transactions-blood
description: "Adds saga-style transactions with compensation to a Blood Golem actor (agent) using golem.saga and golem.repeat_saga. Use when the user asks for transactions, sagas, compensation, rollback, undo logic, or several steps across actors or services that must all happen or none, in a Blood Golem project."
---

# Sagas in Blood actors

`golem.saga<U, T, X>(mut io, work, undo)` runs `work`, which records how to take back each step with `steps.done(u)`. When `work` answers `.Err`, `undo` runs for each recorded step, the last one first.

## What models get wrong

- Record the undo with `steps.done(undo_value)` before the call of each step, not after it and not at the end. A call that fails with an unknown outcome, such as a lost answer, may have happened; recorded first, it is still taken back. So the caller chooses the id of each step (from `golem.idempotency_key()`, which stays the same after a crash), the call takes it, and the undo accepts an id that was never booked. `U` is usually an enum with one case for each kind of step, holding that id.
- `work` and `undo` answer their errors as `Result` values. `.Err` from `work` gives `.Err(.Undone(failure))` after all steps are taken back. `.Err` from `undo` stops taking back: `.Err(.Stuck { failure, undo, left })`, with `left` steps still in place.
- A failure that leaves `work` with `?`, or a cancellation, also takes the steps back, but then the failure goes on to the caller and nobody learns whether undo got stuck. A failure that leaves `undo` with `?` replaces the first one, and the earlier steps stay.
- A crash is no failure. The actor recovers and the saga goes on; calls that had ended do not happen again, but the call that was running happens again. Make each step's call harmless to repeat (booking a code that is booked already changes nothing). Do not add compensation for crashes.
- Undo is a new call, not a rewind. Make it harmless to repeat: cancelling a code that is gone succeeds.
- A saga is not isolated: other actors see each step until it is taken back, and after `Stuck` some steps stay.
- Undo runs inside a shield of 30 seconds, so a cancellation does not stop it halfway.
- Catch errors of other actors (`golem.RemoteError`) and turn them into `.Err` inside `work` and `undo`, but pass `golem.Cancelled` on with `fail`.

## Example: a seat and a room, or neither

<!-- snippet: docs/snippets/host/src/trip.blood#undo -->
```blood
/// How to take back each kind of step.
enum Undo {
    FreeSeat { airline: str, code: str },
    FreeRoom { city: str, code: str },
}

/// Takes back one step. Its errors are answers, so that the saga can report them.
fn take_back(mut io: golem.Io, step: Undo) -> Result<(), str> needs { golem.Api } fails { golem.Cancelled } {
    let done = try {
        match step {
            .FreeSeat { airline, code } => {
                let it = Airline.Client.new(airline)?
                defer Airline.Client.close(move it)
                it.cancel(mut io, code)?
            },
            .FreeRoom { city, code } => {
                let it = Hotel.Client.new(city)?
                defer Hotel.Client.close(move it)
                it.cancel(mut io, code)?
            },
        }
    } catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => return .Err(std.text.show(e)),
    }
    .Ok(done)
}
```

<!-- snippet: docs/snippets/host/src/trip.blood#steps -->
```blood
/// The steps of a trip. The planner chooses the code of each booking, and calls
/// `steps.done` with its undo before it books. So a booking whose answer got
/// lost is taken back as well: cancelling a code that was never booked is fine.
/// An `.Err` makes the saga take back what is recorded.
fn trip_steps(
    mut io: golem.Io,
    mut steps: golem.Steps<Undo>,
    traveler: str,
    airline: str,
    city: str,
) -> Result<(str, str), str> needs { golem.Api } fails { golem.Cancelled } {
    let flights = Airline.Client.new(airline) catch { e => return .Err(std.text.show(e)) }
    defer Airline.Client.close(move flights)
    // Golem records the key, so it stays the same when the actor recovers.
    let seat = "seat-${traveler}-${code_of(golem.idempotency_key())}"
    steps.done(Undo.FreeSeat { airline: airline.clone(), code: seat.clone() })
    flights.book(mut io, seat) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => return .Err(std.text.show(e)),
    }

    let hotel = Hotel.Client.new(city) catch { e => return .Err(std.text.show(e)) }
    defer Hotel.Client.close(move hotel)
    let room = "room-${traveler}-${code_of(golem.idempotency_key())}"
    steps.done(Undo.FreeRoom { city: city.clone(), code: room.clone() })
    hotel.book(mut io, room) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        Refused { why } => return .Err(why.clone()),
        e => return .Err(std.text.show(e)),
    }

    .Ok((seat, room))
}
```

<!-- snippet: docs/snippets/host/src/trip.blood#saga -->
```blood
fn book_trip(mut io: golem.Io, traveler: str, airline: str, city: str) -> Booking
    needs { golem.Api }
    fails { golem.Cancelled }
{
    let out = golem.saga<Undo, (str, str), str>(mut io, { mut io, mut steps =>
        trip_steps(mut io, mut steps, traveler, airline, city)?
    }, { mut io, step =>
        take_back(mut io, step)?
    })?

    match out {
        .Ok((seat, room)) => .Booked { seat: seat.clone(), room: room.clone() },
        .Err(.Undone(why)) => .Undone(why.clone()),
        .Err(.Stuck { failure, undo, left }) => .Stuck { why: "${failure}, then ${undo}", left },
    }
}
```

With the hotel full, the trip answers `Undone("no room left")`, and the airline has no seat left over.

## Starting over

`golem.repeat_saga` has the same arguments. After a complete undo it starts `work` again, for as long as the retry policy for the verb `saga` allows; without a rule of your own, Golem's `default` rule gives three attempts. It answers `.Err(.GaveUp(failure))`, `.Err(.BadPolicy { failure, reason })` or `.Err(.Stuck { .. })`. Load `golem-retry-policies-blood` to change the policy.

## Checking it

```shell
golem actor invoke 'TripPlanner("dan")' book '"vueling"' '"faro"'
golem actor oplog 'Airline("vueling")' --query 'cancel'
```

The oplog of the other actor shows the `cancel` invocations of the undo.

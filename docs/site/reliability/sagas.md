# Sagas

A saga runs work in steps and records how to take back each one. When a later step fails, `golem.saga` takes back the earlier ones, the newest first. That brings the work back to where it started in most cases, but not in all: taking back can fail itself, and other agents see each step while the saga runs.

## A trip is a seat and a room, or neither

A trip planner books a seat with an airline and a room in a hotel. Both are agents of their own. The hotel has three rooms, so the fourth trip fails after its seat was booked, and the saga gives the seat back.

First, an enum says how to take back each kind of step, and a function does it:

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

The planner chooses the code of each booking, records its undo with `steps.done`, and only then books. An `.Err` ends the work:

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
    // Golem records the key, so it stays the same when the agent recovers.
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

`golem.saga` puts the two together:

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

Four travelers book a trip with the same airline and hotel:

```shell
golem agent invoke 'TripPlanner("ana")' book '"vueling"' '"faro"'
golem agent invoke 'TripPlanner("ben")' book '"vueling"' '"faro"'
golem agent invoke 'TripPlanner("cai")' book '"vueling"' '"faro"'
golem agent invoke 'TripPlanner("dan")' book '"vueling"' '"faro"'
golem agent invoke 'Airline("vueling")' seats
```

The first three get `{ tag: "Booked", value: { seat: "seat-ana-d574c93b", room: "room-ana-bc9cc90a" } }` and so on. The fourth gets `{ tag: "Undone", value: "no room left" }`, and the airline lists only the three seats of the others.

## How the steps are taken back

- `work` gets `steps`, a `golem.Steps<U>`. Call `steps.done(undo)` with what `undo` needs to take a step back.
- Call it before the step when you can, with an id that you chose, as the planner does with the codes. A call to another service can fail with an unknown outcome: the answer got lost, but the booking may have happened. A step that records its undo only after success leaves such a booking in place. Undo then has to accept an id that was never booked, as `cancel` does.
- When `work` answers `.Err(failure)`, the saga calls `undo` for each recorded step, the last one first, and answers `.Err(.Undone(failure))`.
- When `undo` answers `.Err`, the saga stops taking back and answers `.Err(.Stuck { failure, undo, left })`. `left` steps, that one and the earlier ones, are still in place.
- When a failure leaves `work` with `?`, or the invocation is cancelled, the steps are taken back as well, and the failure then goes on to the caller. Only an answered `.Err` can tell that taking back got stuck.
- Taking back runs inside a shield of 30 seconds, so a cancellation does not stop it halfway. See [Durability](./durability.md#cancellation-golem-cancelled-and-io-shield).

Let `work` and `undo` answer their errors as `Result` values. A failure that leaves `undo` with `?` takes the place of the first one, and the earlier steps stay as they are.

## Others see the steps, and a crash undoes nothing

Each step is a real change at another agent or service, and others see it until it is taken back. While the fourth trip runs, its seat is booked, and another planner may find the flight full.

The agent is durable, so a crash in the middle of a saga is no failure. Golem brings the agent back to where it was, and the saga goes on. The calls that had ended come from the oplog and do not happen again. The call that was running happens again, so it has to be safe to repeat: `book` with a code that is booked already changes nothing. The codes come from `golem.idempotency_key()`, which Golem records, so they are the same after a crash.

A saga does not rewind time either: taking back a step is a new call, such as `cancel`, that shows up in the logs of both agents. Write the undo calls so that a second call does no harm, as `Airline.cancel` does for a code that is gone.

## Starting over after a failure

`golem.repeat_saga` takes back the steps after a failure and then starts the work again, for as long as the retry policy for the verb `saga` allows:

<!-- snippet: docs/snippets/host/src/trip.blood#repeat -->
```blood
fn book_trip_until_done(mut io: golem.Io, traveler: str, airline: str, city: str) -> Booking
    needs { golem.Api }
    fails { golem.Cancelled }
{
    let out = golem.repeat_saga<Undo, (str, str), str>(mut io, { mut io, mut steps =>
        trip_steps(mut io, mut steps, traveler, airline, city)?
    }, { mut io, step =>
        take_back(mut io, step)?
    })?

    match out {
        .Ok((seat, room)) => .Booked { seat: seat.clone(), room: room.clone() },
        .Err(.GaveUp(why)) => .Undone("gave up: ${why}"),
        .Err(.BadPolicy { failure, reason }) => .Undone("${failure}, and the policy is broken: ${reason}"),
        .Err(.Stuck { failure, undo, left }) => .Stuck { why: "${failure}, then ${undo}", left },
    }
}
```

Without a retry rule of your own, Golem's rule `default` applies, and it allows three attempts in all. For the full hotel, `golem agent invoke 'TripPlanner("eva")' book_until_done '"vueling"' '"faro"'` answers `{ tag: "Undone", value: "gave up: no room left" }`, and the airline's log has three more `book` and three more `cancel` invocations. Between attempts the saga waits as long as the policy says; see [Retries](./retries.md).

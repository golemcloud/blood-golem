# Sagas

A saga runs work in steps and records how to take back each finished step. When a later step fails, `golem.saga` takes back the earlier ones, the newest first, so the work happens completely or not at all.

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

The steps call `steps.done` right after each one has succeeded. An `.Err` ends the work:

<!-- snippet: docs/snippets/host/src/trip.blood#steps -->
```blood
/// The steps of a trip. Each one calls `steps.done` with its undo as soon as
/// it has succeeded. An `.Err` makes the saga take back what is done.
fn trip_steps(
    mut io: golem.Io,
    mut steps: golem.Steps<Undo>,
    traveler: str,
    airline: str,
    city: str,
) -> Result<(str, str), str> needs { golem.Api } fails { golem.Cancelled } {
    let flights = Airline.Client.new(airline) catch { e => return .Err(std.text.show(e)) }
    defer Airline.Client.close(move flights)
    let seat = flights.book(mut io, traveler) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        e => return .Err(std.text.show(e)),
    }
    steps.done(Undo.FreeSeat { airline: airline.clone(), code: seat.clone() })

    let hotel = Hotel.Client.new(city) catch { e => return .Err(std.text.show(e)) }
    defer Hotel.Client.close(move hotel)
    let room = hotel.book(mut io, traveler) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        Refused { why } => return .Err(why.clone()),
        e => return .Err(std.text.show(e)),
    }
    steps.done(Undo.FreeRoom { city: city.clone(), code: room.clone() })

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
golem agent invoke 'TripPlanner("p1")' book '"tap"' '"lisbon"'
golem agent invoke 'TripPlanner("p2")' book '"tap"' '"lisbon"'
golem agent invoke 'TripPlanner("p3")' book '"tap"' '"lisbon"'
golem agent invoke 'TripPlanner("p4")' book '"tap"' '"lisbon"'
golem agent invoke 'Airline("tap")' seats
```

The first three get `{ tag: "Booked", value: { seat: "seat-1-p1", room: "room-1-p1" } }` and so on. The fourth gets `{ tag: "Undone", value: "no room left" }`, and the airline lists only the three seats of the others.

## How the steps are taken back

- `work` gets `steps`, a `golem.Steps<U>`. Call `steps.done(undo)` as soon as a step has succeeded, with what `undo` needs to take it back.
- When `work` answers `.Err(failure)`, the saga calls `undo` for each finished step, the last one first, and answers `.Err(.Undone(failure))`.
- When `undo` answers `.Err`, the saga stops taking back and answers `.Err(.Stuck { failure, undo, left })`. `left` steps, that one and the earlier ones, are still in place.
- When a failure leaves `work` with `?`, or the invocation is cancelled, the steps are taken back as well, and the failure then goes on to the caller. Only an answered `.Err` can tell that taking back got stuck.
- Taking back runs inside a shield of 30 seconds, so a cancellation does not stop it halfway. See [Durability](./durability.md#cancellation-golem-cancelled-and-io-shield).

Let `work` and `undo` answer their errors as `Result` values. A failure that leaves `undo` with `?` takes the place of the first one, and the earlier steps stay as they are.

## A crash does not undo anything

The agent is durable, so a crash in the middle of a saga is no failure. Golem brings the agent back to where it was, and the saga goes on with the next step. The steps that had finished are in the oplog and do not happen again.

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

Without a retry rule of your own, Golem's rule `default` applies, and it allows three attempts in all. For the full hotel, `golem agent invoke 'TripPlanner("q")' book_until_done '"tap"' '"lisbon"'` answers `{ tag: "Undone", value: "gave up: no room left" }`, and the airline's log has three more `book` and three more `cancel` invocations. Between attempts the saga waits as long as the policy says; see [Retries](./retries.md).

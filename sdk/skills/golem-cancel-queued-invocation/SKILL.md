---
name: golem-cancel-queued-invocation
description: "Cancels a call that waits in a Golem actor's (agent's) queue with golem actor cancel-invocation and its idempotency key. Use when asked to cancel, abort or drop a pending, queued or triggered call before it starts."
---

# Cancelling a queued call

An actor runs one call at a time. Calls that arrive meanwhile wait in its queue, and `golem actor get` counts them as `Pending invocation count`. A waiting call can be cancelled by its idempotency key; a call that has started cannot.

```shell
# A slow call keeps the shelf busy: it waits 20 seconds.
golem actor invoke -t 'Shelf("pantry")' inventory 20

# This one waits behind it, with a key of our choice.
golem actor invoke -t -i restock-1 'Shelf("pantry")' restock '["tea"]' 1

golem actor get 'Shelf("pantry")'        # Pending invocation count: 1
golem actor cancel-invocation 'Shelf("pantry")' restock-1
golem actor get 'Shelf("pantry")'        # no pending calls
```

The CLI answers `Canceled`, and the oplog gets a `CANCEL INVOCATION` entry; the restock never runs.

- Without `-i` the CLI picks a key and prints it (`Using generated idempotency key: ...`); with `--format json` it is the field `idempotencyKey`. Note it down if the call may need a cancel.
- `-t` (`--trigger`) returns at once. Without it the CLI waits for the call, so send the call from another shell.
- A Blood method that waits (`golem.sleep`, a promise, another actor) keeps the actor busy for that time, so calls behind it queue up.

The actor ID uses the syntax of `golem-invoke-agent-blood`.

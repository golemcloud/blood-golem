---
name: golem-trigger-agent-blood
description: Triggers a method of an actor (agent) of a Blood Golem application from the command line without waiting for the result, with `golem actor invoke --trigger`, and makes calls happen once with an idempotency key. Use when asked to trigger, enqueue or fire and forget an actor invocation from the shell, or to repeat a CLI call safely.
---

# Triggering a call with `golem actor invoke --trigger`

```shell
golem actor invoke --trigger 'Stock("oil")' refill 5
```

`--trigger` (`-t`) puts the call into the actor's queue and returns at once with `Triggered invocation`. The actor runs it in its turn; its result is not shown. Without `--trigger`, `golem actor invoke` waits and prints the result, such as `{ ok: 7 }`.

## Arguments

- The actor id is `Type(parameters of new)`, quoted for the shell. Leave out parameters that Golem fills in, such as `golem.Settings<T>`.
- Then the method's name as written in Blood, and one shell argument for each parameter in order. A method without parameters takes none.
- Values are in the CLI's fallback TypeScript syntax: `'"tea"'` for a text, `5`, `'["tea", "jam"]'`, `'{ note: "tea", by: 2, tags: ["a"] }'`. See `golem-create-agent-instance-blood` for more, and for the values it cannot read.
- Put `--` before a negative number: `golem actor invoke -t 'Ledger("shop")' book -- -120`.
- If the component is not deployed yet, `golem deploy --yes` first.

## Doing it once

Every call has an idempotency key. With `-i KEY` you choose it, and Golem runs a call with the same key only once. Repeating the command, for example after a lost connection, does not refill twice:

```shell
golem actor invoke -i refill-oil-1 'Stock("oil")' refill 100
golem actor invoke -i refill-oil-1 'Stock("oil")' refill 100
```

Both print `116` here: the second returns the first result. `-i -` asks for a new key, which the CLI prints.

## Later

`--schedule-at` with `--trigger` runs the call at a given time: see `golem-schedule-agent-blood`.

## From code

An actor triggers with `client.m_call(..).trigger()`: see `golem-fire-and-forget-blood`.

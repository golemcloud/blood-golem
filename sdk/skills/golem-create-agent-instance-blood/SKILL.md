---
name: golem-create-agent-instance-blood
description: Creates an instance of an agent type of a Blood Golem application with `golem agent new`, before any method is called, optionally with settings and environment variables. Use when the user asks to create, instantiate, pre-create or set up an agent, or to give one agent its own configuration, from the command line.
---

# Creating an agent with `golem agent new`

An agent exists as soon as something calls it, so creating one first is needed only to give it settings or environment variables of its own. Its `new` runs at once, and the agent then waits for calls.

```shell
golem agent new 'Mailer("billing")' --config 'sender="billing@example.com"' --config daily_limit=1 --env REGION=eu
```

## The agent id

`Type(parameters)`: the name of the agent type in Golem, then the parameters of `new` in their order. Golem fills in injected parameters such as `golem.Settings<T>`, so leave them out: `Mailer` has `new(team: str, settings: golem.Settings<MailSettings>)`, and its id is `Mailer("billing")`. An agent without parameters is `Type()`. Quote the whole id for the shell.

The CLI does not know Blood's syntax. It prints values in its fallback TypeScript syntax, and reads them in that syntax too:

- Texts `"tea"`, numbers `42`, lists `["tea", "jam"]`.
- Records with field names, as in `{ note: "tea", by: 2, tags: ["a"] }`. The structural form `("tea", 2, [])` that `golem agent invoke --help` offers was refused for a Blood record.
- A `golem.Quantity` as `1.5 kg`.
- Results print as `{ ok: .. }` or `{ error: .. }`, and a missing option as `undefined`.
- A negative number after the other arguments needs `--` before it, or the CLI reads it as an option: `golem agent invoke 'Ledger("shop")' book -- -120`.
- No syntax was found for a `std.time.Duration` or for a text with limits (a `str` with `regex` or `languages`). Reach such methods through HTTP or another agent.

A phantom id adds the phantom's UUID in brackets: `Draft("Offer")[e7e1a6c6-e48f-50ff-b8eb-4dc229817946]` (see `golem-multi-instance-agent-blood`).

## Options

- `--config path=value` (repeat it): a setting declared by `golem.Settings<T>`, in Golem's value syntax, so texts are quoted. Dots lead into nested settings: `--config smtp.port=25`. It wins over the value in `golem.yaml`.
- `--env NAME=value` (repeat it): an environment variable, which `std.sys.Env` or `golem.env_var` reads.

Both apply only when the agent is created. For an agent that exists already they change nothing; it keeps what it was created with.

## After creating

```shell
golem agent get 'Mailer("billing")'
golem agent invoke 'Mailer("billing")' sender
```

The second prints `{ ok: "billing@example.com" }`. If the component was never deployed, run `golem deploy --yes` first.

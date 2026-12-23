---
name: golem-quota-blood
description: "Adds resource quotas to a Blood Golem actor (agent) with golem.Quota, Quota.using, reserve and Reservation.commit, split and merge to hand a budget to another actor, and resourceDefaults in golem.yaml. Use when the user asks about rate limits, budgets, API call limits, token limits for language models, capacity or concurrency limits, throttling, or sharing a quota between actors, in a Blood Golem project."
---

# Quotas in Blood

A quota is a share of a resource that all actors of an environment use together. `golem.yaml` declares the resource; the actor reserves before each piece of work and reports what it used.

## What models get wrong

- The name in `golem.Quota.new(name, expected)` must match a key under `resourceDefaults` in `golem.yaml`, for the environment that is deployed to.
- `expected` is what one reservation usually needs, for fairness among actors. It is no limit. `split(n)` cannot move more than the quota expects.
- `golem.Quota` and `golem.Reservation` are linear handles: close every quota with `golem.Quota.close`, usually with `defer`, and end every reservation with `commit(used)` or `close`. `close` counts all of the reservation as used.
- A quota cannot be closed, merged or sent while a reservation of it is open; the compiler refuses it.
- With `enforcementAction: reject`, `reserve` fails with `golem.QuotaExceeded { wait }`. With `throttle` it waits instead; `reserve` takes no `golem.Io`, so that wait holds up the whole actor and cannot be raced or cancelled. Prefer `reject` when the method must be able to give up. Catch `golem.QuotaExceeded` and turn it into an error of the method.
- A quota that is a method parameter is `move tokens: golem.Quota`, and the receiver closes it.

## Declaring the resource

<!-- snippet: docs/snippets/host/golem.yaml#resources -->
```yaml
resourceDefaults:
  local:
    model-tokens:
      limit: {type: Rate, value: 30, period: minute, max: 30}
      enforcementAction: reject
      unit: token
      units: tokens
```

`type` is `Rate` (refills `value` each `period`, up to `max`), `Capacity` (never refills) or `Concurrency` (comes back after use). `enforcementAction` is `reject`, `throttle` or `terminate`. Check with `golem resource list` and `golem resource get <name>`; `golem resource update` changes a definition.

## Using it

`Quota.using` reserves, runs the block, and commits what the block sets its last parameter to:

<!-- snippet: docs/snippets/host/src/summarizer.blood#using -->
```blood
/// Reserves `most` tokens for the call, and reports the tokens it really used.
/// Without a report, all of `most` counts as used.
fn summarize_within(mut io: golem.Io, tokens: golem.Quota, text: str, most: u64) -> str
    needs { golem.Api }
    fails { golem.Cancelled, OverBudget }
{
    tokens.using(mut io, most, { mut io, mut used =>
        let (summary, cost) = call_model(mut io, text)?
        used = cost
        summary
    }) catch {
        golem.QuotaExceeded { wait } => fail over_budget(golem.QuotaExceeded { wait }),
        _ => ?,
    }
}
```

<!-- snippet: docs/snippets/host/src/summarizer.blood#new -->
```blood
fn summarize(mut cx: golem.Cx<str>, text: str, most: u64) -> str fails { golem.Cancelled, OverBudget } {
    // The name is the one in `resourceDefaults`. A typical call needs about 10 tokens.
    let tokens = golem.Quota.new("model-tokens", 10)
    defer golem.Quota.close(move tokens)
    summarize_within(mut cx.io, tokens, text, most)?
}
```

With a budget of 30 a minute and 10 tokens a call, three calls answer `{ ok: "the kettle boils water quickly" }` and the fourth `{ error: { retryInSeconds: 60 } }`.

By hand: `let r = quota.reserve(amount)?`, do the work, `golem.Reservation.commit(move r, used)`. Use `errdefer golem.Reservation.close(move r)` around work that can fail.

## Handing a part to another actor

<!-- snippet: docs/snippets/host/src/summarizer.blood#split -->
```blood
fn summarize_for_me(mut cx: golem.Cx<str>, summarizer: str, text: str) -> str fails { golem.Cancelled, OverBudget } {
    let mine = golem.Quota.new("model-tokens", 20)
    defer golem.Quota.close(move mine)

    let other = Summarizer.Client.new(summarizer) catch { _ => fail OverBudget { retry_in_seconds: .None } }
    defer Summarizer.Client.close(move other)

    // Half of the expected use goes along with the call. The summarizer owns that part now.
    other.summarize_with(mut cx.io, text, mine.split(10)) catch {
        golem.Cancelled {} => fail golem.Cancelled {},
        OverBudget { retry_in_seconds } => fail OverBudget { retry_in_seconds },
        _ => fail OverBudget { retry_in_seconds: .None },
    }
}
```

`quota.merge(move part)` takes back a part that came back, for example in a result.

# Quotas

A quota limits a resource that all actors of an environment share, such as calls to a paid API or tokens of a language model. Each piece of work reserves what it may need, reports what it used, and Golem rejects or holds back work when the resource is used up.

## A budget of model tokens

`golem.yaml` declares the resource, for each environment:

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

A summarizer reserves up to `most` tokens for each call to the model, and reports what the call really used:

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

Each call below uses 10 tokens, so three of them fit into the budget of 30 a minute:

```shell
golem actor invoke 'Summarizer("news")' summarize '"the kettle boils water quickly and then it switches off"' 10
```

The first three answer `{ ok: "the kettle boils water quickly" }`. The fourth answers `{ error: { retryInSeconds: 60 } }`.

## Limits and what happens at the limit

`limit` has one of three types:

- `Rate` refills `value` units every `period` (`second`, `minute`, `hour` or `day`), up to `max`.
- `Capacity` is a fixed amount that never refills.
- `Concurrency` is an amount that comes back when the work is done.

`enforcementAction` says what happens when there is not enough:

- `reject`: `reserve` fails with `golem.QuotaExceeded`, whose `wait` tells when to try again. It is `.None` if Golem does not know, or if the amount is more than the `max` of a rate, which can never work.
- `throttle`: `reserve` waits until there is enough. It takes no `golem.Io`, so this wait holds up the whole actor: it cannot be raced against a timer or anything else, and a cancellation does not end it. Use `reject` when the actor must stay able to give up.
- `terminate`: Golem stops the actor.

The examples on this page use `Rate` with `reject`. `golem resource list` and `golem resource get model-tokens` show the definitions, and `golem resource update` changes one.

## Reserving by hand

`Quota.using` reserves, runs a block, and commits what the block set its last parameter to. When the block does not set it, or fails, all of the reservation counts as used. `reserve` and `Reservation.commit` do the same by hand:

<!-- snippet: docs/snippets/host/src/summarizer.blood#reserve -->
```blood
/// The same by hand: `reserve`, then `commit` what was used.
fn summarize_by_hand(mut io: golem.Io, tokens: golem.Quota, text: str, most: u64) -> str
    needs { golem.Api }
    fails { golem.Cancelled, OverBudget }
{
    let reservation = tokens.reserve(most) catch { e => fail over_budget(e) }
    let (summary, cost) = {
        errdefer golem.Reservation.close(move reservation)
        call_model(mut io, text)?
    }
    golem.Reservation.commit(move reservation, cost)
    summary
}
```

`Reservation.close` gives a reservation up without a report: all of it counts as used. A quota cannot be closed, merged or sent while a reservation of it is open; the borrow checker refuses that.

## Handing a budget to another actor

`golem.Quota` is a value that can travel to another actor as an argument or a result. `split(expected)` makes a new quota for the same resource and moves part of the expected use to it. The receiver takes it as `move tokens: golem.Quota` and closes it when done:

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

`golem actor invoke 'Editor("desk")' summarize_for_me '"news"' '"the kettle boils water quickly and then it switches off"'` answers `{ ok: "the kettle boils water quickly" }`, with tokens from the editor's part of the budget. `merge` takes back a part that `split` made, when it comes back.

## Expected use

`Quota.new(name, expected)` takes the amount that a reservation usually needs. Golem uses it to share the resource fairly among the actors. `split` cannot move more than the quota expects.

::: tip Seen in Golem 1.6.5
After several `kill -9` of the actor's executor in a row, with a used-up `Rate` quota, `reserve` waited 49 seconds for the refill instead of rejecting. Without the crashes it rejects within a tenth of a second. Golem 1.6.6 changed how waiting reservations wake up; we have not tried this case again.
:::

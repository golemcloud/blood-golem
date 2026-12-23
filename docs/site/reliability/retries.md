# Retries

Retry policies say when and how often to try again after a failure. Golem follows them for its own retries of failed host calls, and `golem.retry` follows them for work of your own, such as a call that answers with an error.

## Trying again while the mail server is busy

A mail server answers 503 while it is busy. The policy allows four more attempts with growing pauses, but only after a 503:

<!-- snippet: docs/snippets/host/src/mailer.blood#policy -->
```blood
/// Up to 4 more attempts, 100 ms apart and then longer, but only after a 503.
fn while_busy() -> golem.Retry {
    golem.Retry.exponential(std.time.millis(100), 2.0)
        .clamp(std.time.millis(100), std.time.seconds(2))
        .jitter(0.1)
        .max(4)
        .only(golem.When.is("status-code", .Integer(503)))
}
```

`golem.retry_about` runs the work until it answers `.Ok`, and tells the policy the status code of each failure:

<!-- snippet: docs/snippets/host/src/mailer.blood#retry -->
```blood
/// Sends a letter. Each attempt is one call to the mail server; Golem picks
/// the delay before the next one from the policy, and records it.
fn send_with_retry(mut io: golem.Io, server: str, to: str) -> Sent
    needs { golem.Api }
    fails { golem.Cancelled }
{
    let attempts = 0u32
    let mail = MailServer.Client.new(server, 2) catch { e => return Sent { attempts, outcome: std.text.show(e) } }
    defer MailServer.Client.close(move mail)

    // `about` tells the policy what it may ask about a failure.
    let out = golem.retry_about<str, Bounce>(mut io, while_busy(), { bounce =>
        [("status-code", .Integer(bounce.code.to_i64()))]
    }, { mut io =>
        attempts = attempts + 1
        try { Result<str, Bounce>.Ok(mail.send(mut io, to)?) } catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            Bounce { code } => .Err(Bounce { code }),
            _ => .Err(Bounce { code: 500 }),
        }
    })?

    let outcome = match out {
        .Ok(text) => text.clone(),
        .Err(.GaveUp(bounce)) => "gave up after ${bounce.code}",
        .Err(.BadPolicy { reason, .. }) => "cannot follow the policy: ${reason}",
    }
    Sent { attempts, outcome }
}
```

The server in the example is busy for its first two letters:

```shell
golem actor invoke 'Mailer("smtp")' welcome '"ada@example.com"'
```

```text
{ attempts: 3, outcome: "sent after 3 tries" }
```

A letter to `""` bounces with 550. The condition holds only for 503, so there is no second attempt: `{ attempts: 1, outcome: "gave up after 550" }`.

## How `golem.retry` decides

- Only an answered `.Err` is tried again. A failure that leaves the work with `?` goes on to the caller at once.
- Golem picks and records each delay. An actor that crashes during a delay recovers in the same attempt, and goes on from there.
- `golem.retry` is the same as `golem.retry_about` with nothing to tell. The property `attempt` is always there, and is 1 after the first attempt.
- A policy whose condition asks for a property that nobody told does not apply, so the retry ends with `.Err(.GaveUp(..))` after the first attempt. The same policy without `about` answers `gave up after 503`. Golem 1.6.5 answered `.Err(.BadPolicy { .. })` here.
- `.Err(.BadPolicy { .. })` means that Golem cannot evaluate a condition, for example because it compares a text with a number.

In Golem 1.6, the invocations of an actor run one after another, so other calls to the actor wait in the queue during the delays.

## Building a policy

A policy starts with a schedule and is refined step by step:

- `golem.Retry.never()`, `.immediate()`, `.every(delay)`, `.exponential(base, factor)` and `.fibonacci(first, second)` are the schedules.
- `.max(n)` gives up after `n` retries, and `.within(time)` after some time.
- `.clamp(low, high)` keeps each delay in a range, `.add_delay(d)` adds to it, and `.jitter(f)` adds up to `f` times the delay at random.
- `.only(when)` tries again only where the condition holds.
- `a.then(b)` goes on with `b` once `a` gives up. `a.either(b)` tries again when either does, after the shorter delay, and `a.both(b)` only when both do, after the longer one.

Conditions are `golem.When` values over properties such as `verb`, `uri-host`, `status-code` or `trap-type`: `When.is(name, value)`, `is_not`, `above`, `at_least`, `below`, `at_most`, `one_of`, `known`, `matches` (a glob), `starts_with`, `contains`, and `and`, `or`, `not`. Values are written `.Text("GET")`, `.Integer(503)` or `.Boolean(true)`.

## Rules: the policies that Golem follows

A rule is a policy with a name, a condition and a priority. When a host call fails for a passing reason, Golem looks at the rules whose condition holds and follows the one with the highest priority.

The environment's rules come from `golem.yaml`:

<!-- snippet: docs/snippets/host/golem.yaml#retry-defaults -->
```yaml
retryPolicyDefaults:
  local:
    slow-mail:
      priority: 10
      predicate:
        propEq: { property: "uri-host", value: "mail.example.com" }
      policy:
        countBox:
          maxRetries: 5
          inner:
            clamp:
              minDelay: "200ms"
              maxDelay: "5s"
              inner:
                exponential:
                  baseDelay: "200ms"
                  factor: 2.0
```

After `golem deploy`, `golem retry-policy list` shows `slow-mail`. The same command group has `create`, `get`, `update` and `delete`.

An actor can add rules of its own. They apply to this actor only:

<!-- snippet: docs/snippets/host/src/mailer.blood#rule -->
```blood
/// A rule for this actor. Golem uses it for its own retries of failed host
/// calls that match `when`.
fn add_mail_rule() needs { golem.Api } {
    golem.set_retry(golem.RetryRule {
        name: "mail-server",
        policy: golem.Retry.every(std.time.seconds(1)).max(5),
        when: golem.When.starts_with("uri-host", "mail"),
        priority: 20,
    })
}
```

`golem.retry_rules()` then lists `["mail-server", "slow-mail", "default"]`: the actor's own rules, the environment's rules, and Golem's rule `default`, which allows three attempts in all. `golem.retry_rule(name)` finds one rule, and `golem.remove_retry(name)` removes one of the actor's rules.

`golem.with_retry(rule) { .. }` uses a rule only while the block runs, and then the earlier one with its name. It applies to the whole actor while it is set. Pick a name of your own for it: an environment rule with the same name would stay with the actor afterwards and no longer follow changes.

## Finding the policy for an operation

`golem.find_retry(verb, uri, about)` answers the policy that Golem would follow, or `.None` when no rule matches:

<!-- snippet: docs/snippets/host/src/mailer.blood#find -->
```blood
let found = golem.find_retry(verb, uri, []) catch {
    golem.BadRetry { reason } => fail Refused { why: reason.clone() }
}
```

In the example, `send` to `https://mail.example.com/v1` finds `slow-mail` at first, and `mail-server` once the actor has added it with its higher priority. `get` to `https://other.org/` finds `default`. A found `golem.Retry` can go straight into `golem.retry`.

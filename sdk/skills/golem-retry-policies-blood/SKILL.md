---
name: golem-retry-policies-blood
description: "Configures retry policies for a Blood Golem actor (agent): golem.Retry and golem.When builders, golem.retry and golem.retry_about for work of the actor, rules with golem.set_retry, golem.with_retry and golem.find_retry, retryPolicyDefaults in golem.yaml, and golem retry-policy on the command line. Use when the user asks about retries, backoff, exponential delays, jitter, transient errors, trying again after a 503, or how Golem repeats failed calls, in a Blood Golem project."
---

# Retry policies in Blood

There are two uses of a policy:

- Rules: named policies with a condition and a priority. Golem follows the matching rule with the highest priority for its own retries of failed host calls. They come from `golem.yaml`, from `golem retry-policy`, or from `golem.set_retry` in the actor.
- `golem.retry(mut io, policy) { mut io => .. }`: the actor's own loop. Use it when a call answers with an error that Golem does not see as a failure, such as a `Bounce { code: 503 }` from another actor.

## What models get wrong

- `golem.retry` tries again only after an answered `.Err`. A failure that leaves the block with `?` goes on at once. Make the block return `Result<T, X>`, and `fail golem.Cancelled {}` on.
- A condition on a property that the block does not report ends the loop with `.Err(.BadPolicy { .. })`, here `Property not found: status-code`. Report it with `golem.retry_about`, whose `about` turns a failure into properties. `attempt` is always there.
- Golem picks and records each delay, so do not sleep yourself. Golem 1.6 runs one invocation of an actor at a time, so other calls to the actor wait during the delays.
- `golem.set_retry` changes the rules of this actor until `golem.remove_retry`. `golem.with_retry(rule) { .. }` restores the earlier rule afterwards; give it a name of its own.
- Durations come from `std.time.millis(n)` and `std.time.seconds(n)`.

## The actor's own loop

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

With a server that is busy twice, this answers `{ attempts: 3, outcome: "sent after 3 tries" }`; a 550 gives one attempt.

Builders: `Retry.never()`, `.immediate()`, `.every(d)`, `.exponential(base, factor)`, `.fibonacci(a, b)`, then `.max(n)`, `.within(time)`, `.clamp(low, high)`, `.add_delay(d)`, `.jitter(f)`, `.only(when)`, `.then(next)`, `.either(other)`, `.both(other)`. Conditions: `When.is`, `is_not`, `above`, `at_least`, `below`, `at_most`, `one_of`, `known`, `matches`, `starts_with`, `contains`, `and`, `or`, `not`, with values `.Text(..)`, `.Integer(..)`, `.Boolean(..)`.

## Rules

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

`golem.retry_rules()` lists the actor's rules, the environment's rules and `default`, the rule that applies when nothing else matches (three attempts in all). `golem.retry_rule(name)` reads one. `golem.find_retry(verb, uri, about)` answers the `golem.Retry` that Golem would follow, or `.None`.

In `golem.yaml`, per environment:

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

After `golem deploy`, check with `golem retry-policy list`; `create`, `get`, `update` and `delete` manage rules without a deployment.

Sagas that start over follow the rule for the verb `saga`; load `golem-add-transactions-blood`.

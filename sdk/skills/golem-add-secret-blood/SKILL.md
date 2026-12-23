---
name: golem-add-secret-blood
description: Adds secrets, such as API keys, passwords and tokens, to a Blood Golem agent with `golem.Secret<T>` fields of its settings, and manages them with `golem secret` and `secretDefaults`. Use when the user needs credentials or other sensitive values in a Blood agent that must not be checked into golem.yaml or appear in results or logs.
---

# Secrets in a Blood agent

A secret is a field of type `golem.Secret<T>` in a `@derive(golem.Config)` struct (see `golem-add-config-blood`). It holds no value: `secret.reveal<T>()` asks Golem for the current one, each time it is called. There is no attribute such as `secret` to add.

<!-- snippet: docs/snippets/agents/src/mailer.blood#config -->
```blood
/// How the mailer reaches its mail server.
@derive(golem.Config)
pub struct Smtp {
    pub host: str,
    pub port: u16,
    pub password: golem.Secret<str>,
}

/// The settings of a mailer. They come from `golem.yaml`, the command line, or
/// the agent that creates the mailer.
@derive(golem.Config)
pub struct MailSettings {
    pub sender: str,
    /// `.None` when nobody set it.
    pub daily_limit: Option<u32>,
    pub api_key: golem.Secret<str>,
    @golem.Config(nested: true) pub smtp: Smtp,
}
```

## Revealing

`reveal` fails with `golem.SecretFailure`, either `.Config(golem.ConfigError)` or `.Reveal(..)`. Neither is a `golem.Schema` type, and their texts can name the secret, so map them to a failure of your own:

<!-- snippet: docs/snippets/agents/src/mailer.blood#read -->
```blood
/// Reads the settings again for each call, so that a changed value shows up.
fn mail_settings() -> MailSettings needs { golem.Api } fails { Unconfigured } {
    golem.settings<MailSettings>() catch {
        golem.ConfigError.Denied(setting) => fail Unconfigured { why: "may not read ${setting}" },
        golem.ConfigError.Unusable { setting, reason } => fail Unconfigured { why: "${setting}: ${reason}" },
    }
}

/// A secret holds no value until `reveal` asks Golem for the current one.
fn reveal(secret: golem.Secret<str>) -> str needs { golem.Api } fails { Unconfigured } {
    secret.reveal<str>() catch {
        golem.SecretFailure.Config(_) => fail Unconfigured { why: "no access to the secret" },
        golem.SecretFailure.Reveal(_) => fail Unconfigured { why: "the secret has no value" },
    }
}
```

<!-- snippet: docs/snippets/agents/src/mailer.blood#send -->
```blood
fn send(mut state: u32, to: str) -> str fails { Unconfigured, LimitReached } {
    let s = mail_settings()?
    if s.daily_limit is .Some(limit) && state >= limit { fail LimitReached { limit } }

    // A real mailer would hand these to its mail server, and never return them.
    let key = reveal(s.api_key)?
    let password = reveal(s.smtp.password)?

    state = state + 1
    "mail ${state} from ${s.sender} to ${to} via ${s.smtp.host}:${s.smtp.port}, key of ${key.len()} and password of ${password.len()} characters"
}
```

- Reveal the secret where it is used, and do not keep it in the state, a result, a failure or a log line. The state is saved in Golem's oplog and in snapshots.
- A changed value shows up at the next `reveal`, without a restart.
- `secret.handle()` gives a `golem.SecretHandle<T>`, which another agent can receive as a parameter and reveal, if Golem lets it.

## Values

Secrets belong to an environment, not to an agent. Their paths are the field names in camelCase: `api_key` is `apiKey`, `smtp.password` stays `smtp.password`. For development, `golem.yaml` can hold defaults; never put real credentials there:

<!-- snippet: docs/snippets/agents/golem.yaml#secrets -->
```yaml
# Only for development. Secret paths are in camelCase: `api_key` is `apiKey`.
secretDefaults:
  local:
    apiKey: "dev-key-123"
    smtp:
      password: "dev"
```

On a server, use the command line. `--type` takes a type name of another language, such as `string`; Blood's `str` is refused with `Malformed secret type provided`. Values are quoted like other Golem values:

```shell
golem secret create apiKey --type string --value '"sk-live-0123456789"' --update-existing
golem secret update apiKey --value '"sk-live-0123456789"'
golem secret list
```

`golem secret list` shows `***` in place of the values. Without `--value`, `golem secret create` asks for the value without showing it, and `--value-stdin` reads it from a pipe.

## Check

After `golem deploy --yes`, `golem agent invoke 'Mailer("ops")' send '"ana@example.com"'` reports the lengths of both secrets, `key of 11 and password of 3 characters` with the defaults above, and 18 after the update.

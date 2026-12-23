---
name: golem-add-secret-blood
description: Adds secrets, such as API keys, passwords and tokens, to a Blood Golem actor (agent) with `golem.Secret<T>` fields of its settings, and manages them with `golem secret` and `secretDefaults`. Use when the user needs credentials or other sensitive values in a Blood actor that must not be checked into golem.yaml or appear in results or logs.
---

# Secrets in a Blood actor

A secret is a field of type `golem.Secret<T>` in a `@derive(golem.Config)` struct (see `golem-add-config-blood`). It holds no value: `secret.reveal<T>()` asks Golem for the current one, each time it is called. There is no attribute such as `secret` to add.

<!-- snippet: docs/snippets/actors/src/mailer.blood#config -->
```blood
/// How the mailer reaches its mail server.
@derive(golem.Config)
pub struct Smtp {
    pub host: str,
    pub port: u16,
    pub password: golem.Secret<str>,
}

/// The settings of a mailer. They come from `golem.yaml`, the command line, or
/// the actor that creates the mailer.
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

<!-- snippet: docs/snippets/actors/src/mailer.blood#read -->
```blood
/// Reads the settings of this actor. A new value in golem.yaml reaches it
/// only after an update; a new secret at the next `reveal`.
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

<!-- snippet: docs/snippets/actors/src/mailer.blood#send -->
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
- A changed secret shows up at the next `reveal`, without a restart. Ordinary settings do not; see `golem-add-config-blood`.
- `secret.handle()` gives a `golem.SecretHandle<T>`, which another actor can receive as a parameter and reveal, if Golem lets it.

## Values

Secrets belong to an environment, not to an actor. Their paths are the field names in camelCase: `api_key` is `apiKey`, `smtp.password` stays `smtp.password`. For development, `golem.yaml` can hold defaults; never put real credentials there:

<!-- snippet: docs/snippets/actors/golem.yaml#secrets -->
```yaml
# Only for development. Secret paths are in camelCase: `api_key` is `apiKey`.
secretDefaults:
  local:
    apiKey: "dev-key-123"
    smtp:
      password: "dev"
```

On a server, use the command line, and keep the value out of the shell history: pipe it in with `--value-stdin`, or leave out the value and type it at the hidden prompt. `--type` takes a type name of another language, such as `string`; Blood's `str` is refused with `Malformed secret type provided`. Values are quoted like other Golem values:

```shell
printf '%s\n' "\"$API_KEY\"" | golem secret create apiKey --type string --value-stdin --update-existing
golem secret update apiKey   # asks for the value without showing it
golem secret list
```

`golem secret list` shows `***` in place of the values. `--value '".."'` also works, but leaves the value in the shell history.

A secret that the settings require has to exist in each environment where the actor runs. Without it, a new actor does not start: its creation fails with `Required agent secret api_key does not exist`. An actor that exists already fails at its next `reveal` with `No secret for key api_key exists in environment`; Golem counts that as a failed call, and the actor refuses calls until the secret is back and `golem actor revert '<id>' --number-of-invocations 1` takes the call back.

The oplog keeps the headers of every outgoing HTTP request, `Authorization` too. A key sent in a header is therefore readable in `golem actor oplog` and by every oplog processor installed on the actor (`golem-manage-plugins`). Treat the oplog and those processors as sensitive.

## Check

After `golem deploy --yes`, `golem actor invoke 'Mailer("ops")' send '"ana@example.com"'` reports the lengths of both secrets, `key of 11 and password of 3 characters` with the defaults above, and 18 after the update.

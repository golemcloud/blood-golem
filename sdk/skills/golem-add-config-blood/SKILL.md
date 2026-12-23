---
name: golem-add-config-blood
description: Adds typed settings (actor configuration) to a Blood Golem actor (agent) with `@derive(golem.Config)` and `golem.Settings<T>`, and sets them in golem.yaml, on the command line, or from a calling actor. Use when the user asks for actor config, settings, options per environment, configuration values, or `golem actor new --config` in a Blood project. For secret values use golem-add-secret-blood as well.
---

# Typed settings for a Blood actor

Settings are a struct with `@derive(golem.Config)`. An actor receives them by a parameter `settings: golem.Settings<T>` of `new`. Golem fills that parameter in; callers and actor ids never mention it.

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

- A field is a value, an `Option` (`.None` when nobody set it), a `golem.Secret<T>`, or with `@golem.Config(nested: true)` another config struct. Without `nested: true` a struct field counts as one value, and the compiler says `no impl of golem.Schema for docs_actors.Smtp`.
- `new` may take several `golem.Settings<..>` parameters, of different structs.

<!-- snippet: docs/snippets/actors/src/mailer.blood#mailer -->
```blood
/// Sends mail for a team: `Mailer("ops")`.
@derive(golem.Actor)
pub service Mailer {
    /// Golem fills in `settings`. Callers pass only the team.
    fn new(team: str, settings: golem.Settings<MailSettings>) -> u32

    /// Who the mail comes from.
    fn sender(state: u32) -> str fails { Unconfigured }

    /// Sends a mail, and tells how. The secrets stay secret.
    fn send(mut state: u32, to: str) -> str fails { Unconfigured, LimitReached }

    /// Asks the mailer of another team, which gets its own sender if it is new.
    fn sender_of(mut cx: golem.Cx<u32>, team: str, sender: str) -> str
        fails { golem.Cancelled, golem.RemoteError, Unconfigured }
}
```

## Reading them

Do not keep the settings in the state. `golem.settings<T>()` reads them from anywhere in the actor. They come from the revision the actor runs and from the values given at its creation, so a new value in `golem.yaml` reaches an existing actor only after `golem actor update '<id>' --await` (`golem-update-running-agents`). Only secrets change without an update (`golem-add-secret-blood`). It fails with `golem.ConfigError`, which is no `golem.Schema` type, so turn it into a failure of your own:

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

## Giving them values

In `golem.yaml`, under the actor type. The keys are the field names as written in Blood, nested with indentation:

<!-- snippet: docs/snippets/actors/golem.yaml#agents -->
```yaml
# Every actor type of the component, by its name in Golem.
agents:
  Cart: {}
  Stock: {}
  Checkout: {}
  Mailer:
    # Settings use the names of the fields.
    config:
      sender: shop@example.com
      smtp:
        host: mail.example.com
        port: 587
  Prices: {}
  Draft: {}
  Desk: {}
  Restocker: {}
  Batch: {}
  Ledger: {}
  Inspector: {}
  Shelf: {}
  Shipping: {}
```

On the command line, when the actor is created. Values use Golem's value syntax, so texts are quoted; dots lead into nested settings:

```shell
golem actor new 'Mailer("billing")' --config 'sender="billing@example.com"' --config daily_limit=1 --config smtp.port=25
```

From another actor, for an actor that does not exist yet:

<!-- snippet: docs/snippets/actors/src/mailer.blood#override -->
```blood
fn sender_of(mut cx: golem.Cx<u32>, team: str, sender: str) -> str
    fails { golem.Cancelled, golem.RemoteError, Unconfigured }
{
    // `set` replaces a setting, but only for an actor that does not exist yet.
    let other = Mailer.Client.new_call(golem.NewOptions.new().set("sender", sender), team)?
    defer Mailer.Client.close(move other)
    other.sender(mut cx.io)?
}
```

`NewOptions.set` and `--config` change nothing for an actor that exists already: it keeps the settings it was created with. A value given at creation wins over `golem.yaml`. A changed `golem.yaml` reaches existing actors only through an update, as above.

## Check

`blood test` with `golem.problems()` (see `golem-add-agent-blood`) checks the declarations. After `golem deploy --yes`, `golem actor invoke 'Mailer("billing")' sender` prints `{ ok: "billing@example.com" }`.

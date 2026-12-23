# Configuration and secrets

Settings let the same actor code run with different values per environment or per actor, and secrets keep credentials out of the code and out of `golem.yaml`. Both are typed: a struct says what an actor expects, and Golem checks the values against it.

## Settings are a struct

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

`@derive(golem.Config)` turns each field into a setting:

- A plain value, such as `str` or `u16`, must be set.
- An `Option<T>` is `.None` when nobody set it.
- A `golem.Secret<T>` is a [secret](#secrets-are-revealed-when-needed).
- A struct needs `@golem.Config(nested: true)` and its own derive. Without the attribute, the field counts as one value and the compiler says `no impl of golem.Schema for docs_actors.Smtp`.

## `new` receives them

A parameter `settings: golem.Settings<T>` of `new` adds the settings to the actor. Golem fills it in, so callers and actor ids leave it out: the mailer below is `Mailer("ops")`. `new` may take several such parameters for different structs.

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

## Read them when you need them

`golem.settings<T>()` reads the settings from anywhere in the actor. Golem keeps them, so they need no place in the state. An actor gets its settings from the revision it runs and from the values given at its creation; a changed value in `golem.yaml` reaches an existing actor only when it is updated, with `golem actor update '<id>' --await`. Measured: after a deploy with a new sender, the existing `Mailer("cfg")` still answered `shop@example.com` and a new one `orders@example.com`; after the update, the old one answered `orders@example.com` as well. Only secrets change without an update. It fails with `golem.ConfigError`, which says which setting is missing or of the wrong type. That type is no `golem.Schema`, so a method turns it into a failure of its own:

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

## Values come from three places

`golem.yaml` gives defaults for an actor type. The keys are the field names as written in Blood:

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

The command line gives values to one actor when it is created. They use Golem's value syntax, so texts are quoted, and dots lead into nested settings:

```shell
golem actor new 'Mailer("billing")' --config 'sender="billing@example.com"' --config daily_limit=1
golem actor new 'Mailer("x1")' --config 'smtp.port=25'
```

An actor can create another one with settings of its own, with `golem.NewOptions.set`:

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

A value given at creation wins over `golem.yaml`: `Mailer("billing")` answers `billing@example.com`, the others `shop@example.com`. For an actor that exists already, `--config` and `set` change nothing; it keeps the settings it was created with. Asked a second time with another sender, `sender_of` still returned `sales@example.com`.

## Secrets are revealed when needed

A `golem.Secret<T>` field holds no value. `secret.reveal<T>()` asks Golem for the current one, each time:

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

`reveal` fails with `golem.SecretFailure`. Turn it into a failure that does not repeat the secret's name or value, as `reveal` in the mailer does. Keep the revealed value out of the state, results, failures and logs: the state is stored in Golem's log and in snapshots.

## Secrets belong to an environment

Secrets are not part of an actor's settings in `golem.yaml`; they are stored per environment. Their paths are the field names in camelCase: `api_key` becomes `apiKey`, and `smtp.password` stays. For development, `secretDefaults` in `golem.yaml` fills them in:

<!-- snippet: docs/snippets/actors/golem.yaml#secrets -->
```yaml
# Only for development. Secret paths are in camelCase: `api_key` is `apiKey`.
secretDefaults:
  local:
    apiKey: "dev-key-123"
    smtp:
      password: "dev"
```

Never put real credentials there; that file is checked in. On a server, use the command line, and keep the value out of the shell history: pipe it in with `--value-stdin`, or leave out the value and type it at the hidden prompt:

```shell
printf '%s\n' "\"$API_KEY\"" | golem secret create apiKey --type string --value-stdin --update-existing
golem secret update apiKey   # asks for the value without showing it
golem secret list
```

- `--type` takes a type name from another SDK, such as `string`. Blood's `str` is refused with `Malformed secret type provided`.
- `--value '".."'` also works, but leaves the value in the shell history.
- `golem secret list` shows `***` instead of values.

A new value reaches running actors at their next `reveal`: after `golem secret update`, the mailer reported a key of 18 characters instead of 11, without a restart.

A secret that the settings require has to exist in each environment where the actor runs. Without it, a new actor does not start: its creation fails with `Required agent secret api_key does not exist`. An actor that exists already fails at its next `reveal` with `No secret for key api_key exists in environment`. That counts as a failed call, and the actor refuses calls until the secret is back and `golem actor revert '<id>' --number-of-invocations 1` takes the call back.

::: warning The oplog keeps request headers
Golem's log keeps the headers of every outgoing HTTP request, `Authorization` too. A key sent in a header can be read with `golem actor oplog` and by every oplog processor installed on the actor. Treat the oplog and those plugins as sensitive.
:::

# Configuration and secrets

Settings let the same agent code run with different values per environment or per agent, and secrets keep credentials out of the code and out of `golem.yaml`. Both are typed: a struct says what an agent expects, and Golem checks the values against it.

## Settings are a struct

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

`@derive(golem.Config)` turns each field into a setting:

- A plain value, such as `str` or `u16`, must be set.
- An `Option<T>` is `.None` when nobody set it.
- A `golem.Secret<T>` is a [secret](#secrets-are-revealed-when-needed).
- A struct needs `@golem.Config(nested: true)` and its own derive. Without the attribute, the field counts as one value and the compiler says `no impl of golem.Schema for docs_agents.Smtp`.

## `new` receives them

A parameter `settings: golem.Settings<T>` of `new` adds the settings to the agent. Golem fills it in, so callers and agent ids leave it out: the mailer below is `Mailer("ops")`. `new` may take several such parameters for different structs.

<!-- snippet: docs/snippets/agents/src/mailer.blood#mailer -->
```blood
/// Sends mail for a team: `Mailer("ops")`.
@derive(golem.Agent)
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

`golem.settings<T>()` reads the settings from anywhere in the agent. Golem keeps them, so they need no place in the state, and reading them each time lets a changed value show up. It fails with `golem.ConfigError`, which says which setting is missing or of the wrong type. That type is no `golem.Schema`, so a method turns it into a failure of its own:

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

## Values come from three places

`golem.yaml` gives defaults for an agent type. The keys are the field names as written in Blood:

<!-- snippet: docs/snippets/agents/golem.yaml#agents -->
```yaml
# Every agent type of the component, by its name in Golem.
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

The command line gives values to one agent when it is created. They use Golem's value syntax, so texts are quoted, and dots lead into nested settings:

```shell
golem agent new 'Mailer("billing")' --config 'sender="billing@example.com"' --config daily_limit=1
golem agent new 'Mailer("x1")' --config 'smtp.port=25'
```

An agent can create another one with settings of its own, with `golem.NewOptions.set`:

<!-- snippet: docs/snippets/agents/src/mailer.blood#override -->
```blood
fn sender_of(mut cx: golem.Cx<u32>, team: str, sender: str) -> str
    fails { golem.Cancelled, golem.RemoteError, Unconfigured }
{
    // `set` replaces a setting, but only for an agent that does not exist yet.
    let other = Mailer.Client.new_call(golem.NewOptions.new().set("sender", sender), team)?
    defer Mailer.Client.close(move other)
    other.sender(mut cx.io)?
}
```

A value given at creation wins over `golem.yaml`: `Mailer("billing")` answers `billing@example.com`, the others `shop@example.com`. For an agent that exists already, `--config` and `set` change nothing; it keeps the settings it was created with. Asked a second time with another sender, `sender_of` still returned `sales@example.com`.

## Secrets are revealed when needed

A `golem.Secret<T>` field holds no value. `secret.reveal<T>()` asks Golem for the current one, each time:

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

`reveal` fails with `golem.SecretFailure`. Turn it into a failure that does not repeat the secret's name or value, as `reveal` in the mailer does. Keep the revealed value out of the state, results, failures and logs: the state is stored in Golem's log and in snapshots.

## Secrets belong to an environment

Secrets are not part of an agent's settings in `golem.yaml`; they are stored per environment. Their paths are the field names in camelCase: `api_key` becomes `apiKey`, and `smtp.password` stays. For development, `secretDefaults` in `golem.yaml` fills them in:

<!-- snippet: docs/snippets/agents/golem.yaml#secrets -->
```yaml
# Only for development. Secret paths are in camelCase: `api_key` is `apiKey`.
secretDefaults:
  local:
    apiKey: "dev-key-123"
    smtp:
      password: "dev"
```

Never put real credentials there; that file is checked in. On a server, use the command line:

```shell
golem secret create apiKey --type string --value '"sk-live-0123456789"' --update-existing
golem secret update apiKey --value '"sk-live-0123456789"'
golem secret list
```

- `--type` takes a type name from another SDK, such as `string`. Blood's `str` is refused with `Malformed secret type provided`.
- Without `--value`, `create` asks for the value without showing it; `--value-stdin` reads it from a pipe.
- `golem secret list` shows `***` instead of values.

A new value reaches running agents at their next `reveal`: after `golem secret update`, the mailer reported a key of 18 characters instead of 11, without a restart.

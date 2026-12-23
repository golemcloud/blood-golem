---
name: golem-tools-middleware-blood
description: Writes Golem function (tool) middleware in Blood with `@derive(golem.Middleware)`: code between a function and its callers that checks, logs, changes, repeats or refuses calls, or adapts one function to another interface. Use when the user asks for validation, a policy, quotas, auditing or logging of calls, or a new version of a function's commands on top of an old one, in a Blood Golem application.
---

# Function middleware in Blood

A middleware is a Blood `service` with `@golem.Middleware(version: "..")` and `@derive(golem.Middleware)`. It goes into the component's `App` like a Golem function, and `golem.yaml` says around which Golem function it sits. There are three kinds:

- transparent: an operation for each command it handles, with the command's name, parameters and result. All other commands go to the function as they are.
- for any function: a single operation that takes `mut call: golem.WrappedCall`.
- adapter: `presents: "name", presents_version: "2.0.0"` shows other commands than the function below.

## What a model gets wrong

- `next: Words.Client` is the layer below (the next middleware or the function). The SDK lends it for this call only: never keep it. Call it like any client, as often as needed.
- `installed: golem.Installed<S>` has the parameters from `golem.yaml` in `installed.settings`, a `@derive(golem.Schema)` struct, and `installed.function` and `installed.command`. All operations take the same `S`.
- Parameters that an operation does not need can be left out. Failures of the function that it does not declare still reach the caller; with `golem.RemoteError` declared, `?` on `next` passes on why the layer below refused.
- Streams go on with `next.top_call(..).start_from(mut stdin)?` and `run.pipe(mut io, mut stdout, mut stderr)?`. `start_from` must come before anything is read from `stdin`: Golem 1.6 cannot pass the rest on. To look at the input first, `read_all` it and send the bytes with `run_with`. A command without stderr pipes into `golem.Output.nowhere()`, which you close.
- In a transparent operation, a custom error of the layer below becomes `RemoteError.Unexpected` with its name and value, and the caller of the middleware gets an invalid result. A missing command becomes `RemoteError.Refused("there is no command ..")`, which reaches the caller as invalid input. `RemoteError` has no `InvalidResult`. `WrappedCall.forward` loses nothing.

## Transparent: a limit

<!-- snippet: docs/snippets/functions/src/middleware.blood#budget -->
```blood
/// What one call of `words top` may ask for. `golem.yaml` sets it.
@derive(golem.Schema)
pub struct Allowance {
    /// The most words that one call may print.
    pub most: u32,
}

/// Keeps the answers of `words` short.
@golem.Middleware(version: "1.0.0")
@derive(golem.Middleware)
pub service Budget {
    /// Refuses a limit above the allowance, and passes the streams on.
    fn top(
        mut io: golem.Io,
        next: Words.Client,
        installed: golem.Installed<Allowance>,
        limit: u32,
        all: bool,
        ignore_case: bool,
        mut stdin: golem.Input,
        mut stdout: golem.Output,
    ) -> Vec<Frequency> fails { golem.Cancelled, golem.ConstraintViolation, golem.RemoteError, golem.InputFailed, NoWords }
}

layer Budget.Live: Budget needs { golem.Api } {
    fn top(
        mut io: golem.Io,
        next: Words.Client,
        installed: golem.Installed<Allowance>,
        limit: u32,
        all: bool,
        ignore_case: bool,
        mut stdin: golem.Input,
        mut stdout: golem.Output,
    ) -> Vec<Frequency> fails { golem.Cancelled, golem.ConstraintViolation, golem.RemoteError, golem.InputFailed, NoWords } {
        let most = installed.settings.most
        if all || limit > most {
            fail golem.ConstraintViolation { reason: "`${installed.function} ${installed.command}` prints at most ${most} words" }
        }

        // The input goes on as it is: nothing may read it before `start_from`.
        let run = next.top_call(.Some(limit), false, ignore_case).start_from(mut stdin)?
        defer golem.FunctionRun.close(move run)
        let stderr = golem.Output.nowhere()
        defer golem.Output.close(move stderr)
        run.pipe(mut io, mut stdout, mut stderr)?
        // With two failures, `wait` gives `golem.OneOf2`, in the order of their names.
        match run.wait(mut io)? {
            .Ok(shown) => shown,
            .Err(.First(e)) => fail e,
            .Err(.Second(e)) => fail e,
        }
    }
}
```

## For any function: a log

<!-- snippet: docs/snippets/functions/src/middleware.blood#journal -->
```blood
/// What the journal writes in front of each line.
@derive(golem.Schema)
pub struct JournalSettings { pub prefix: str }

/// Writes each call of any function to the log of the actor that makes it.
@golem.Middleware(version: "1.0.0")
@derive(golem.Middleware)
pub service Journal {
    fn handle(mut io: golem.Io, mut call: golem.WrappedCall, installed: golem.Installed<JournalSettings>)
        fails { golem.Cancelled }
}

layer Journal.Live: Journal needs { golem.Api, std.Log } {
    fn handle(mut io: golem.Io, mut call: golem.WrappedCall, installed: golem.Installed<JournalSettings>)
        fails { golem.Cancelled }
    {
        let prefix = installed.settings.prefix
        std.Log.info("${prefix}${call.function} ${call.command}: started")
        // Makes the call below. Its result and its output go to the caller.
        call.forward(mut io)?
        std.Log.info("${prefix}${call.function} ${call.command}: ${call.failure() ?? "done"}")
    }
}
```

`call.forward(mut io)?` makes the call below; its output and result go to the caller. Before it, `call.params()?` gives the arguments as JSON, `call.set_params(..)` changes them, `call.stdin.read_all(mut io)` reads the input and `call.set_stdin(bytes)` replaces it, and `call.set_result(..)` answers without calling the function. After it, `call.result()` and `call.failure()` say what happened, and `call.capture(mut io)` returns the output instead of passing it on. The log of a middleware goes to the actor that made the call.

## Adapter

<!-- snippet: docs/snippets/functions/src/middleware.blood#adapter -->
```blood
/// An old function, which only knows grams and cents.
@golem.Function(version: "1.0.0")
@derive(golem.Function)
pub service Shipping {
    /// What it costs to send a parcel, in cents.
    fn quote(grams: u32) -> u32
}

layer Shipping.Live: Shipping needs { golem.Api } {
    fn quote(grams: u32) -> u32 { 500 + grams / 100 }
}

/// Shows `shipping` 2.0.0 to its callers, in kilograms and euros.
@golem.Middleware(version: "1.0.0", presents: "shipping", presents_version: "2.0.0")
@derive(golem.Middleware)
pub service KiloShipping {
    /// What it costs to send a parcel.
    @golem.command(path: "quote parcel", read_only: true)
    @golem.arg.doc(kilos: "The weight of the parcel.")
    fn quote(mut io: golem.Io, next: Shipping.Client, kilos: u32) -> str
        fails { golem.Cancelled, golem.RemoteError }
}

layer KiloShipping.Live: KiloShipping needs { golem.Api } {
    fn quote(mut io: golem.Io, next: Shipping.Client, kilos: u32) -> str
        fails { golem.Cancelled, golem.RemoteError }
    {
        let cents = next.quote(mut io, kilos * 1000)?
        "${cents / 100}.${if cents % 100 < 10 { "0" } else { "" }}${cents % 100} EUR"
    }
}
```

Callers now see `shipping quote parcel 3`; the old `quote` is gone for them.

## golem.yaml

```yaml
components:
  app:main:
    tools:
      words:
        middleware:          # from the caller to the function
          - name: journal
            parameters: {prefix: "function call: "}
          - name: budget
            parameters: {most: 10}
      shipping:
        middleware:
          - name: kilo-shipping
tools:
  words: {}
  shipping: {}
  middleware:
    journal: {component: "app:main"}
    budget: {component: "app:main"}
    kilo-shipping: {component: "app:main"}
```

The names are the service names in kebab case (`KiloShipping` is `kilo-shipping`). The parameters are read like JSON: a `u32` is a number, but a `u64` has to be a text such as `"10"`.

## Check it

`Budget.describe().problems()` compares the middleware with the function it wraps; assert in a unit test that it is `[]`. Live: `golem actor invoke 'Editor("e1")' top '"the cat"' 12` fails with `AgainstRules`, and the log lines of `Journal` appear in the output of `golem actor invoke` (and of `golem actor stream`).

## A streaming call through middleware does not survive a crash

A call of a function with streams through any middleware that is interrupted while it streams (a crash or restart of the executor) never finishes: replay stands still. No workaround is known in Golem 1.6.5. The same call without middleware recovers.

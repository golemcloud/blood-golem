# Function middleware

Middleware stands between a Golem function and its callers. It can check, log, change, repeat or refuse calls, or show callers another version of a function's commands. You write it in Blood as a `service` with `@derive(golem.Middleware)`, and `golem.yaml` says around which function it sits.

## A limit on one command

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

It goes into the component's `App` like a function. In `golem.yaml`, the application names the component that implements it, and the component whose actors call the function lists it:

```yaml
components:
  app:main:
    tools:
      words:
        middleware:
          - name: journal
            parameters: {prefix: "function call: "}
          - name: budget
            parameters: {most: 10}
tools:
  words: {}
  middleware:
    journal: {component: "app:main"}
    budget: {component: "app:main"}
```

Calls go through the list from the top: here first `journal`, then `budget`, then the function. The name of a middleware is the service name in kebab case.

```shell
$ golem actor invoke 'Editor("e1")' top '"the cat"' 12
{ error: { tag: "AgainstRules", value: "`words top` prints at most 10 words" } }
```

## What an operation gets

A transparent middleware has an operation for each command that it handles, with the command's name, result and parameters. Commands without one go to the function as they are. An operation can also take:

- `next: Words.Client`, the layer below: the next middleware, or the function. It is the function's client, and can be called any number of times. The SDK lends it for this call only, so do not keep it.
- `installed: golem.Installed<S>`, with the parameters from `golem.yaml` in `installed.settings`, and the names in `installed.function` and `installed.command`. `S` is a struct with `@derive(golem.Schema)`, the same for all operations. Its fields are read like JSON: a `u32` is a number, but a `u64` has to be a text.
- the standard streams, as the function itself has them.

Parameters that it does not need can be left out. Failures of the function that it does not declare still reach the caller. With `golem.RemoteError` among its failures, `?` on a call of `next` passes on why the layer below refused.

## Streams go through

`start_from(mut stdin)` hands the caller's input to the layer below, and `run.pipe(mut io, mut stdout, mut stderr)` passes its output on, whatever the size. It has to come before anything is read from `stdin`: Golem 1.6 cannot pass on the rest of an input. To look at the input first, read it with `read_all` and send the bytes with `run_with`.

::: warning Golem 1.6.5: a streaming call through middleware does not survive a crash
A call of a function with streams through any middleware that is interrupted while it streams, by a crash or a restart of the executor, never finishes: its replay stands still. No workaround is known. The same call without middleware recovers.
:::

## A middleware for any function

An operation called `handle` that takes `mut call: golem.WrappedCall` sees every call of every function it is installed for:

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

`call.forward(mut io)?` makes the call below, and its output and result go to the caller. The lines that a middleware logs go to the log of the actor that called the function:

```text
[INFO    ] [] function call: words longest: done
[INFO    ] [] function call: words longest: `two words` is more than one word
```

Before `forward`, `call.params()?` returns the arguments as JSON and `call.set_params(..)` changes them. `call.stdin.read_all(mut io)` reads the input, and `call.set_stdin(bytes)` gives the call below another one. `call.set_result(..)` answers without calling the function at all. After `forward`, `call.result()` and `call.failure()` tell what came back, and `set_result` can change it. `call.capture(mut io)` makes the call and returns what it printed instead of passing it on.

## Errors keep their kind

`WrappedCall.forward` passes every error on as it is. A typed operation passes on `Refused` and `AgainstRules`. A custom error of the layer below, which its client does not know, becomes `RemoteError.Unexpected` with the name and the value of the error, so the caller gets an invalid result instead of the error. A command that the layer below does not have becomes `Refused` ("there is no command .."), and the caller gets invalid input.

## An adapter shows another function

`presents` and `presents_version` make a middleware show other commands than the function below, such as a new version. It describes them with the attributes of `golem.Function`:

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

```yaml
components:
  app:main:
    tools:
      shipping:
        middleware:
          - name: kilo-shipping
```

Callers now see `shipping quote parcel 3`, which answers `5.30 EUR`. The old `quote` with grams is gone for them.

## A unit test compares it with the function

`describe().problems()` finds what Golem would refuse, and commands that do not match the function below:

<!-- snippet: docs/snippets/functions/src/tools_tests.blood#describe-tests -->
```blood
test "Golem takes the function and the middleware" {
    assert docs_functions.Words.describe().problems() == []
    assert docs_functions.Budget.describe().problems() == []
    assert docs_functions.Journal.describe().problems() == []
    assert docs_functions.KiloShipping.describe().problems() == []
}
```

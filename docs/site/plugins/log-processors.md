# Log processors

A log processor is a plugin that Golem feeds with the log of other actors: every invocation, every result, every line they log. Use one to send what actors do to a monitoring system, or to audit them. In Blood it is a `service` with `@derive(golem.LogProcessor)`, in a component of its own.

## A processor that reports methods

<!-- snippet: docs/snippets/functions/processor/src/activity.blood#processor -->
```blood
/// A plugin that tells a web server which methods the actors have started.
namespace docs_functions_processor;

/// What the processor remembers between two batches. Golem saves it now and then.
@derive(std.Json)
pub struct Seen { pub batches: u64 }

/// One report to the server.
@derive(std.Json)
pub struct Report {
    pub actor: str,
    /// The number of the first entry: with `actor` it tells a repeated report apart.
    pub first: u64,
    pub started: Vec<str>,
}

@derive(golem.LogProcessor)
pub service Activity {
    fn new() -> Seen
    fn process(mut cx: golem.Cx<Seen>, mut batch: golem.LogBatch) fails { golem.Cancelled, golem.NotProcessed }
}

/// The method that an entry starts, if it starts one.
pub fn started(entry: golem.api.oplog.PublicOplogEntry) -> Option<str> {
    match entry {
        .AgentInvocationStarted(start) => match start.invocation {
            .AgentMethodInvocation(call) => .Some(call.method_name.clone()),
            .AgentInitialization(_) => .Some("new"),
            _ => .None,
        },
        _ => .None,
    }
}

fn refused(reason: str) -> golem.NotProcessed { golem.NotProcessed { reason: reason.clone() } }

pub layer Activity.Live: Activity needs { golem.Api } {
    fn new() -> Seen { Seen { batches: 0 } }

    fn process(mut cx: golem.Cx<Seen>, mut batch: golem.LogBatch) fails { golem.Cancelled, golem.NotProcessed } {
        // The parameters of the plugin, from `golem.yaml`.
        let .Some(url) = batch.setting("url") else { fail refused("the plugin needs the parameter `url`") }

        let methods: Vec<str> = []
        batch.read() { _, entry => if started(entry) is .Some(m) { methods.push(m.clone()) } } catch {
            e => fail refused("the log cannot be read: ${std.text.show(e)}")
        }
        cx.with_state { mut seen => seen.batches = seen.batches + 1 }
        if methods.is_empty() { return }

        let report = Report { actor: batch.actor().agent_id, first: batch.first, started: methods }
        let answer = golem.HttpRequest.post(url).json(report).send(mut cx.io) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            _ => fail refused("the server does not answer"),
        }
        // A failure does not bring the batch back: Golem goes on with the next one.
        let status = answer.status
        golem.HttpResponse.close(move answer)
        if status < 200 || status >= 300 { fail refused("the server answers with ${status}") }
    }
}
```

The component has the processor and nothing else:

<!-- snippet: docs/snippets/functions/processor/src/main.blood#processor-main -->
```blood
/// The entry point of the plugin. A component with a log processor has nothing else.
namespace docs_functions_processor.main;

layer App: golem.Component needs { golem.Api, docs_functions_processor.Activity } {
    fn serve(mut call: golem.Call) fails { golem.Cancelled } { docs_functions_processor.Activity.serve(mut call)? }
}

@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_functions_processor.Activity.Live, App } { golem.entry.dispatch(export, state, args) }
    }
}
```

The receiver gets one report for each batch with a new invocation:

```json
{"actor":"Editor(\"watched\")","first":4,"started":["new"]}
{"actor":"Editor(\"watched\")","first":23,"started":["longest"]}
{"actor":"Editor(\"watched\")","first":88,"started":["count"]}
```

## The service has two operations

`new` returns the state, which derives `std.Json`: Golem saves it after every ten batches, so that the processor recovers faster. `process` gets a `golem.LogBatch`, a part of the log of one actor:

- `batch.read() { number, entry => .. }` calls the block for each entry, in the same form that `golem.read_log` has. It empties the batch, so it works once.
- `batch.setting("url")` reads a parameter of the plugin from `golem.yaml`.
- `batch.actor()` is the actor, `batch.metadata` what Golem knew about it, and `batch.first` the number of the first entry.
- `batch.take_raw()` gives the entries as Golem stores them, for a processor that only passes them on.

Golem may run several instances of the processor at the same time, also for the same actor, so the state is only good for what may be incomplete, such as a count.

## A component of its own

In an application, `blood run .golem-blood.blood -- component` adds a package for it:

```shell
blood run .golem-blood.blood -- component activity activity
```

It copies the actor template. Replace the files in `activity/src` with the processor, and add the component with the template `blood-log-processor` instead of `blood`. Leave out the actor that the command suggests:

```yaml
components:
  app:activity:
    dir: activity
    templates: blood-log-processor
```

The other template does not build it: `this package has a golem.LogProcessor, but it is built as 'actors'`.

## Register, grant and install the plugin

First deploy, and find the id and revision of the component, and the id of the environment:

```shell
golem deploy --yes
golem component get app:activity
```

Then describe the plugin in a file, and register it:

```yaml
name: activity
version: "1.0.0"
description: Tells a web server which methods the actors have started
icon: icon.svg
homepage: https://example.com/activity
specs:
  type: OplogProcessor
  componentId: 01a2a460-4950-7ae3-bdd6-9e3a8b51dc10
  componentRevision: 0
```

```shell
golem plugin register plugin.yaml
golem plugin get activity 1.0.0
```

The `icon` path is relative to the folder you run `golem` in. `plugin get` shows the plugin's id.

The environment needs a grant before an application in it can install the plugin. Golem 1.6.5's CLI has no command for it, and without it `golem deploy` fails with `Plugin activity/1.0.0 is not available in this environment`. Golem's API gives the grant; on a local server the token is the built-in one:

```shell
curl -X POST "http://localhost:9881/v1/envs/$ENVIRONMENT_ID/plugins" \
  -H "Authorization: Bearer 5c832d93-ff85-4a8f-9803-513950fdfdb1" \
  -H "Content-Type: application/json" \
  -d "{\"pluginRegistrationId\": \"$PLUGIN_ID\"}"
```

Now `golem.yaml` installs it for the actors to watch, with its parameters:

```yaml
agents:
  Editor:
    plugins:
      - name: activity
        version: "1.0.0"
        parameters:
          url: http://127.0.0.1:18397/activity
```

After `golem deploy --yes`, actors of that type that are created afterwards send their logs. Actors that existed before stay on their old revision of the component, which has no plugin.

## Switching it off for one actor

```shell
golem actor deactivate-plugin --plugin-name activity 'Editor("watched")'
golem actor activate-plugin --plugin-name activity 'Editor("watched")'
```

What the actor does while the plugin is off is never sent: after `activate-plugin` the processor gets only new entries.

## A failed batch is lost

Golem does not hand a batch over again when `process` fails with it.

- A processor that fails with `golem.NotProcessed { reason }` loses that batch. Golem writes the reason into the log of the processor and goes on with the next one. What `process` changed in the state stays. The example fails when the server answers with a status outside 200 to 299, so that the reason is in the log, but the report of that batch is not sent again.
- A crash of Golem in the middle of `process` goes on where it was, but a report can arrive twice. The second one is about the same entries, so `actor` and `first` tell the receiver that it knows it already. Do not use the header `idempotency-key` for this, which Golem adds to HTTP requests: when the processor and the actors belong to different applications, Golem 1.6 can process a batch twice after a crash, and the two requests have different keys.
- The numbers of two batches of an actor can have a gap, where Golem has written entries only for itself.
- A processor that starts to watch an old actor gets everything that the actor ever wrote, in one batch.

::: danger Golem 1.6: a trap stops the processor for good
- After a trap, such as a failed `assert` or an index out of range, Golem does not use the processor again, and later logs are lost. Check what you read, and fail with `golem.NotProcessed` instead.
- Golem remembers the parameters of a plugin for each version: actors with other parameters for the same version may get the ones of the first actor. Register a new version to change them.
- Golem decodes all entries of a batch with the revision that the actor has now. Where a batch contains an update of the actor, arguments and results before it can be missing. `golem.read_log` with the same actor and `batch.first` uses the right revision for each entry.
:::

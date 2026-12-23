---
name: golem-log-processor-blood
description: Writes a Golem log processor (an oplog processor plugin) in Blood with `@derive(golem.LogProcessor)`, builds it as a component of its own, registers it as a plugin and enables it for actors (agents). Use when the user asks to watch, export, forward or audit what other actors do, send their logs or invocations to a monitoring system, or write a Golem plugin in Blood.
---

# A log processor in Blood

A log processor is a plugin: Golem hands it the log (oplog) of every actor that has the plugin installed, in batches. It is a Blood `service` with `@derive(golem.LogProcessor)`, alone in a component of its own, with no actors or Golem functions.

## What a model gets wrong

- The service has exactly two operations: `fn new() -> S` and `fn process(mut cx: golem.Cx<S>, mut batch: golem.LogBatch) fails { golem.Cancelled, golem.NotProcessed }`. `S` derives `std.Json`; Golem saves it after every ten batches.
- The component uses the template `blood-log-processor`, not `blood`. Its build refuses the wrong one: `this package has a golem.LogProcessor, but it is built as 'actors'`.
- `batch.read() { n, entry => .. }` empties the batch: it works once. `batch.setting("url")` reads the plugin parameters from `golem.yaml`; `batch.actor()` and `batch.first` name the actor and the number of its first entry.
- Never trap (`assert`, an index out of range): after a trap Golem 1.6 does not use the processor again, and later logs are lost. Fail with `golem.NotProcessed { reason }` instead: Golem writes the reason into the log of the processor, goes on with the next batch, and does not send these entries again: a failed batch is lost.
- Check the status of an HTTP answer (`answer.status`, or `answer.is_ok()`) and fail with `NotProcessed` outside 200 to 299, so that the reason reaches the log.
- Effects can happen twice: after a crash a request that was under way can arrive again. Let the receiver recognize it by `actor` and `first`, not by the header `idempotency-key` that Golem adds to HTTP requests: it can be another one the second time.
- Golem 1.6 caches the plugin parameters per plugin version: actors with other parameters for the same version may get those of the first actor. Register a new version to change them.

## The processor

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

## A component of its own

```shell
blood run .golem-blood.blood -- component activity activity
```

This copies the actor template into `activity/`. Replace its `src/` with the two files above, and add the component to `golem.yaml` with the other template (leave out the actor that the command suggests):

```yaml
components:
  app:activity:
    dir: activity
    templates: blood-log-processor
```

## Register and enable it

1. `golem deploy --yes`, then find the component's id and revision: `golem component get app:activity` (the environment id is there as well).
2. Write `plugin.yaml` and register it:

   ```yaml
   name: activity
   version: "1.0.0"
   description: Tells a web server which methods the actors have started
   icon: icon.svg          # a path relative to where you run golem
   homepage: https://example.com/activity
   specs:
     type: OplogProcessor
     componentId: 01a2a460-4950-7ae3-bdd6-9e3a8b51dc10
     componentRevision: 0
   ```

   ```shell
   golem plugin register plugin.yaml
   golem plugin get activity 1.0.0      # shows its id
   ```

3. Grant it to the environment. Golem's CLI has no command for this; until it does, deploying fails with `Plugin activity/1.0.0 is not available in this environment`. On a local server the token is the built-in one:

   ```shell
   curl -X POST "http://localhost:9881/v1/envs/$ENVIRONMENT_ID/plugins" \
     -H "Authorization: Bearer 5c832d93-ff85-4a8f-9803-513950fdfdb1" \
     -H "Content-Type: application/json" \
     -d "{\"pluginRegistrationId\": \"$PLUGIN_ID\"}"
   ```

4. Install it for the actors to watch, and deploy again:

   ```yaml
   agents:
     Editor:
       plugins:
         - name: activity
           version: "1.0.0"
           parameters:
             url: http://127.0.0.1:18397/activity
   ```

Actors of that type that are created afterwards send their logs. Actors that existed before stay on their old revision of the component, which has no plugin, and are not watched. `golem actor deactivate-plugin --plugin-name activity 'Editor("e1")'` stops it for one actor, and `golem actor activate-plugin ..` starts it again; what the actor did in between is not sent.

## Old actors arrive in one batch

A processor that starts to watch an old actor gets its whole log in one batch. The numbers of two batches can have a gap. Golem decodes all entries of a batch with the actor's current revision, so arguments from before an update can be missing; `golem.read_log` with the actor and `batch.first` uses the right one. `batch.take_raw()` gives the entries as Golem stores them, to pass them on.

---
name: golem-logging-blood
description: "Adds logging to a Blood Golem actor (agent) with Blood's own std.Log, levels, fields, targets and spans, plus std.sys.Stdio output, and shows the logs with golem actor invoke and golem actor stream. Use when the user asks about logging, log levels, debug output, printing, structured fields, or seeing what an actor wrote, in a Blood Golem project."
---

# Logging in Blood actors

Actors log with Blood's own `std.Log`. `golem.Log`, part of `golem.Machine`, writes each event to the actor's log. Nothing else needs to be set up, as long as the entry point provides `golem.Machine`.

## What models get wrong

- There is no Golem logging API to learn: use `std.Log.debug`, `info`, `warn`, `error`, `trace`, or `std.Log.log(level, target, message)`. Library code needs only `needs { std.Log }`.
- An actor's layer has to list `std.Log` (and `std.sys.Stdio` for output) in `needs`, as in `pub layer Thermostat.Live: Thermostat needs { golem.Api, std.Log, std.sys.Stdio }`.
- Fields are a list of `std.log.Field`: `.Str(key, value)`, `.Int(key, i64)`, `.Uint(key, u64)`, `.Float(key, f64)`, `.Bool(key, bool)`. Golem has no place for them, so they appear after the message as `key=value`.
- The target becomes Golem's context, shown in brackets; the plain functions have an empty one, `[]`.
- Events are oplog entries. They are not written again when the actor recovers.
- There is no standard input. `std.sys.Stdio.write_out` returns a failure to catch; `eprintln` does not.
- A negative number on the command line needs `--` before it.

## Example

<!-- snippet: docs/snippets/host/src/thermostat.blood#log -->
```blood
/// Plain library code: it needs only `std.Log`, and knows nothing of Golem.
pub fn report(room: str, celsius: i32) needs { std.Log } {
    std.Log.debug("measuring ${room}")
    std.Log.info("measured", [.Str("room", room), .Int("celsius", celsius.to_i64())])
    if celsius < 16 { std.Log.warn("too cold", [.Int("celsius", celsius.to_i64())]) }

    // The target, here `sensors`, becomes the context of the event in Golem.
    if celsius < -40 { std.Log.log(.Error, "sensors", "the sensor is broken") }
}
```

<!-- snippet: docs/snippets/host/src/thermostat.blood#stdio -->
```blood
fn measure(state: str, celsius: i32) {
    report(state, celsius)
    std.sys.Stdio.write_out(std.bytes.of_str("${state}: ${celsius} °C\n")) catch { _ => () }
    std.sys.Stdio.eprintln("written to standard error")
}
```

```shell
golem actor invoke 'Thermostat("attic")' measure -- -50
```

```text
[DEBUG   ] [] measuring attic
[INFO    ] [] measured room=attic celsius=-50
[WARN    ] [] too cold celsius=-50
[ERROR   ] [sensors] the sensor is broken
[STDOUT  ] attic: -50 °C
[STDERR  ] written to standard error
```

## Seeing logs

- `golem actor invoke` prints the events of the invocation while it runs.
- `golem actor stream '<actor>'` connects to an actor and prints its log, standard output and standard error, starting with what it wrote before.
- `golem actor oplog '<actor>' --query 'log AND broken'` searches the oplog for log entries with a word.

## Spans

`std.Log.span(name, fields)` opens a span; `span.end()` or `span.end_with(.Ok, fields)` closes it. `golem.with_span(name) { span => span.set(k, v) }` sets attributes during the work. To send spans and logs to a collector, load `golem-enable-otlp-blood`.

# Logging and tracing

Actors log and trace with Blood's own `std.Log`. `golem.Log`, part of `golem.Machine`, writes each event to the actor's log and turns each span into a span of Golem's invocation context, so ordinary Blood libraries that log run unchanged. The OTLP plugin then sends both to a collector of your choice.

## Logging from library code

This function needs only `std.Log`:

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

An actor calls it, and also writes to standard output and standard error:

<!-- snippet: docs/snippets/host/src/thermostat.blood#stdio -->
```blood
fn measure(state: str, celsius: i32) {
    report(state, celsius)
    std.sys.Stdio.write_out(std.bytes.of_str("${state}: ${celsius} °C\n")) catch { _ => () }
    std.sys.Stdio.eprintln("written to standard error")
}
```

`golem actor invoke` shows what an invocation writes while it runs:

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

`--` lets the negative number through as an argument.

## What ends up in the log

- The five levels of `std.Log`, from `trace` to `error`, become Golem's levels.
- The target of an event, here `sensors`, becomes its context, which the CLI shows in brackets. `std.Log.info` and its siblings have an empty target.
- Golem's log has no place for fields, so `golem.Log` writes them after the message as `key=value`. A value with a space or a quote is written as a JSON string.
- Every event is an entry in the oplog. When the actor recovers, Golem does not write it again.

`golem actor stream 'Thermostat("attic")'` connects to an actor and shows its log, standard output and standard error, starting with what it wrote before.

## Spans

`std.Log.span` opens a span, and `end` or `end_with` closes it. Golem nests each new span in the one that is open, so the `parent` that `std.Log.span_at` takes has no effect. Fields become attributes of the span:

<!-- snippet: docs/snippets/host/src/thermostat.blood#spans -->
```blood
/// Each step of the heating gets a span, inside the span of the whole run.
fn heat_up(room: str, from: i32, to: i32) -> str needs { golem.Api, std.Log } {
    let run = std.Log.span("heat", [.Str("room", room)])
    defer run.end()

    let steps = 0u32
    for t in from..to {
        let step = std.Log.span("step")
        steps = steps + 1
        step.end_with(.Ok, [.Int("celsius", t.to_i64() + 1)])
    }

    // An attribute that is known only at the end: `golem.with_span` can set it.
    golem.with_span("check") { span => span.set("steps", "${steps}") }

    if golem.current_span() is .Some(here) { here.trace_id.to_hex() } else { "" }
}
```

- `golem.with_span(name) { span => .. }` runs a block in a span. `span.set(name, value)` adds an attribute while the work goes on, and `span.started()` tells when it began.
- `golem.current_span()` is the trace and the span that the code runs in, as an `Option<std.log.SpanContext>`. It is `.None` if Golem has no valid ids for them.
- `golem.span_ids()` lists the open spans from the innermost one out, and `golem.span_attributes(inherited)` and `golem.span_attribute(name)` read attributes.

## Passing the trace on

Golem adds the trace headers to the HTTP requests that an actor sends. `golem.trace_headers()` answers them for other uses, such as a message to a queue:

<!-- snippet: docs/snippets/host/src/thermostat.blood#headers -->
```blood
fn trace_headers(state: str) -> Vec<(str, str)> { golem.trace_headers() }
```

It answers `[["traceparent", "00-eacd4b77ef404dbf856b19b625952c04-ec493edd7624c943-00"]]`. `golem.with_trace_headers(false) { .. }` sends requests without them.

## Sending traces and logs to a collector

Golem has a built-in plugin, `golem-otlp-exporter`, that sends traces, logs and metrics to an OTLP collector over HTTP. `golem plugin list` shows it with its version. Turn it on for a component in `golem.yaml`, and deploy again:

```yaml
components:
  docs:host:
    plugins:
      - name: golem-otlp-exporter
        version: "1.5.9"
        parameters:
          endpoint: "http://localhost:4318"
          signals: "traces,logs"
```

`signals` takes `traces`, `logs` and `metrics`, separated by commas. Actors created after the deployment send to the endpoint: `POST /v1/traces` with JSON that holds the spans of the example, `heat`, three times `step` and `check` with its attribute `steps`, and `POST /v1/logs` with lines such as `too cold celsius=12`.

::: warning A plugin breaks `golem.revert_last` in Golem 1.6.5
The plugin adds its own entries to the oplog after each invocation. `golem.revert_last` from another actor then fails with `Stale count-based revert resolution: expected oplog index 26, found 28`. `golem actor revert --number-of-invocations 1` still works. See [History](./history.md).
:::

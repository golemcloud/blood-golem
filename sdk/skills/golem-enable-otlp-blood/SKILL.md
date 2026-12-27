---
name: golem-enable-otlp-blood
description: "Enables the built-in golem-otlp-exporter plugin for a Blood Golem component to send traces, logs and metrics to an OpenTelemetry (OTLP) collector, and adds custom spans with std.Log.span and golem.with_span, and trace headers with golem.trace_headers. Use when the user asks about OpenTelemetry, OTLP, tracing, Jaeger, Grafana, spans, trace propagation, or exporting telemetry, in a Blood Golem project."
---

# OpenTelemetry for Blood actors

Golem has a built-in oplog processor plugin, `golem-otlp-exporter`, that sends OTLP/HTTP with JSON to a collector. Blood code needs no exporter library: spans and events of `std.Log` become Golem's spans and log entries through `golem.Machine`, and the plugin exports those.

## What models get wrong

- Do not add an OpenTelemetry SDK to the Blood package. Turn on the plugin in `golem.yaml` and deploy.
- Ask the server for the version: `golem plugin list` shows `golem-otlp-exporter` and its version (1.5.9 on Golem 1.6.5). Use that version.
- `golem actor activate-plugin` and `golem actor deactivate-plugin` turn the plugin on and off for one actor.
- The plugin writes entries of its own into each actor's oplog. In Golem 1.6.5 `golem.revert_last` from another actor then fails with `Stale count-based revert resolution`; `golem actor revert --number-of-invocations` still works.
- `std.Log.span_at` takes a parent, but Golem always nests a new span in the open one, so the parent has no effect.

## Turning it on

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

Put it under your own component. `signals` takes `traces`, `logs` and `metrics`, separated by commas. Then `golem deploy`. The collector receives `POST /v1/traces` and `POST /v1/logs`.

## Spans from Blood code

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

Fields of `std.Log.span` and `end_with` become attributes, as does `span.set` in `golem.with_span`. The export of the example holds the spans `heat`, three `step` and `check` with the attribute `steps`.

- `golem.current_span()` answers the trace id and span id as an `Option<std.log.SpanContext>`; `.trace_id.to_hex()` prints the trace id.
- `golem.span_ids()`, `golem.span_attributes(inherited)` and `golem.span_attribute(name)` read the open spans.
- `golem.trace_headers()` answers the `traceparent` header to send with a message. `golem.with_trace_headers(false) { .. }` runs code whose HTTP requests go without the trace headers that Golem adds.

For plain logging, load `golem-logging-blood`.

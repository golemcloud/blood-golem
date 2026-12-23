---
name: golem-add-webhook-blood
description: Gives a Blood Golem actor (agent) a one-time callback URL with `golem.Webhook`, hands it to an outside service, and waits durably until that service POSTs to it once. Use when a payment provider, CI job or another service calls back once with a result, or the user wants a callback URL or an actor that waits for one external HTTP event. For services that deliver many events to one URL, retry deliveries or sign them in headers, such as GitHub or Stripe webhooks, use golem-http-router-blood instead.
---

# Webhooks

`golem.Webhook.new()` creates a URL that takes one POST. `wait` or `wait_json<T>` returns its body. The wait survives restarts of the actor, as a promise of Golem does.

<!-- snippet: docs/snippets/web/src/checkout.blood#types -->
```blood
/// What the payment service posts to the webhook.
@derive(std.Json, golem.Schema, Eq, Show)
pub struct PaymentEvent {
    pub status: str,
    pub cents: u64,
}

/// The payment did not go through.
@derive(golem.Schema, Eq, Show)
pub struct PaymentFailed { pub why: str }
```

<!-- snippet: docs/snippets/web/src/checkout.blood#checkout -->
```blood
/// A webhook needs an HTTP mount, also when no method is an endpoint. Its URLs are
/// `/webhooks/payments/<id>`; without `webhook` they are `/webhooks/checkout/<id>`.
@derive(golem.Actor)
@golem.Actor(mount: "/checkouts/{id}", webhook: "/payments")
pub service Checkout {
    /// The state tells whether the order is paid.
    fn new(id: str) -> bool

    /// Asks the payment service at `provider` for `cents`, and waits until it calls back.
    @golem.post(path: "/pay")
    fn pay(mut cx: golem.Cx<bool>, provider: str, cents: u64) -> PaymentEvent
        fails { golem.Cancelled, PaymentFailed }
}
```

<!-- snippet: docs/snippets/web/src/checkout.blood#live -->
```blood
pub layer Checkout.Live: Checkout needs { golem.Api } {
    fn new(id: str) -> bool { false }

    fn pay(mut cx: golem.Cx<bool>, provider: str, cents: u64) -> PaymentEvent
        fails { golem.Cancelled, PaymentFailed }
    {
        let hook = golem.Webhook.new() catch { _ => fail PaymentFailed { why: "no webhook" } }
        defer golem.Webhook.close(move hook)

        // Only this method knows the URL, so it hands it to the payment service itself.
        let request = golem.HttpRequest.post(provider).json(PaymentEvent { status: "open", cents })
            .header("X-Callback", hook.url())
        let answer = request.send(mut cx.io) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            _ => fail PaymentFailed { why: "the payment service is out of reach" },
        }
        let status = answer.status
        golem.HttpResponse.close(move answer)
        if status >= 300 { fail PaymentFailed { why: "the payment service answered ${status}" } }

        // Waits as long as it takes, also across restarts. Until this method ends, the
        // other calls to this actor wait in its queue.
        let event = hook.wait_json<PaymentEvent>(mut cx.io) catch {
            golem.Cancelled {} => fail golem.Cancelled {},
            golem.BadValue { reason } => fail PaymentFailed { why: reason.clone() },
        }
        cx.with_state { mut paid => paid = event.status == "paid" }
        event
    }
}
```

## Hand the URL out from the method that waits

Golem 1.6 runs the calls of one actor one after another. While `pay` waits, every other call to this actor, also one that only reads, stays in the queue until `pay` ends. So a second method cannot tell anybody the URL. The method that creates the webhook sends `hook.url()` to the outside service itself, here in the `X-Callback` header of the request that starts the payment.

## Facts about the URL

- The actor needs `mount` in `@golem.Actor(..)` and an entry under `httpApi` in golem.yaml, even when it has no endpoints.
- The URL is `http://<domain>/webhooks/<suffix>/<id>`. The suffix is the actor type in kebab case (`checkout`), or what `webhook: "/payments"` says.
- The first POST completes the webhook, and Golem answers it with 204. Later POSTs also get 204 and change nothing. A GET is a 404.
- `wait_json<T>` decodes with `std.Json`, where a `u64` is a JSON number. A body that does not decode fails with `golem.BadValue`, and the webhook is used up all the same: a second POST cannot repair it.
- The actor gets only the body, no headers, so it cannot check a signature header. A service that retries, sends many events or signs them needs a router endpoint (golem-http-router-blood).
- The URL needs no session: whoever has it can complete the webhook with any body. Treat it as a secret, give it only to the service, and check the result with the service before you trust it.
- `golem.Webhook.close` gives up the wait; use it with `defer`.

## Try it

```shell
curl -H 'Content-Type: application/json' \
  -d '{"provider":"https://pay.example.com/payments","cents":"1250"}' \
  http://docs-web.localhost:9006/checkouts/order-7/pay &
# The payment service gets X-Callback: http://docs-web.localhost:9006/webhooks/payments/AC5D...
curl -d '{"status":"paid","cents":1250}' 'http://docs-web.localhost:9006/webhooks/payments/AC5D...'
```

The first request answers `{"cents":"1250","status":"paid"}` once the second has arrived. In the endpoint's own body `cents` is a string, as Golem writes every `u64`.

For a value that another actor or a person provides instead of an HTTP request, use `golem.Promise`, which `Webhook` is built on.

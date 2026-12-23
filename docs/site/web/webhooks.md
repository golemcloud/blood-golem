# Webhooks

A webhook is a URL that an outside service calls once, for example when a payment has gone through. The actor hands the URL to the service and waits until the call arrives, for as long as it takes and across restarts.

## A checkout that waits for its payment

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

The checkout starts the payment, and the payment service learns the URL from the `X-Callback` header:

```shell
$ curl -H 'Content-Type: application/json' \
    -d '{"provider":"https://pay.example.com/payments","cents":"1250"}' \
    http://docs-web.localhost:9006/checkouts/order-7/pay
```

The request waits. The payment service receives `{"status":"open","cents":1250}` with a header such as `X-Callback: http://docs-web.localhost:9006/webhooks/payments/AC5DaGVja291dC...`, and calls it when the customer has paid:

```shell
$ curl -d '{"status":"paid","cents":1250}' http://docs-web.localhost:9006/webhooks/payments/AC5DaGVja291dC...
```

Golem answers this with 204, and the first request answers `{"cents":"1250","status":"paid"}`.

## The method that waits hands out the URL

Golem 1.6 runs the calls of one actor one after another. While `pay` waits for its webhook, every other call to the same checkout stays in the queue until `pay` has ended, also a call that only reads. A second method therefore cannot return the URL of the webhook. The method that creates the webhook has to give it to the outside service itself: in the request that starts the job, as `pay` does, or in a message to another actor.

## The URL has a fixed form

A webhook URL is `http://<domain>/webhooks/<suffix>/<id>`. The suffix is the name of the actor type in kebab case, `checkout` here, unless `webhook: "/payments"` in `@golem.Actor(..)` sets it. The actor needs a `mount` and an entry under `httpApi` in `golem.yaml`, also when it has no endpoints.

## The first POST counts

- The first `POST` to the URL completes the webhook, and Golem answers 204.
- Later `POST`s also get 204, and change nothing.
- A `GET` to the URL is a 404.
- `wait` returns the body as bytes. `wait_json<T>` decodes it with `std.Json`, so a `u64` in it is a JSON number, unlike in the bodies of endpoints. A body that does not decode fails with `golem.BadValue`, and the webhook is used up all the same.
- The actor gets only the body: no headers, so no signature header either.

A webhook therefore suits a service that calls back once. A service such as GitHub or Stripe delivers many events to one URL, retries a delivery that it thinks failed, and signs each one in a header; give it an endpoint of a [router](./routers.md), which sees every request with its headers and chooses the status.

::: warning
The URL needs no session and no signature: whoever has it can complete the webhook with any body. Treat the URL as a secret, send it only to the service, and check the body before you trust it, for example by asking the service for the state of the payment.
:::

## The wait survives a crash

The webhook is a promise of Golem. When the actor crashes while it waits, Golem starts it again from its log: a request to the payment service that had finished is not sent a second time, and the actor goes on waiting for the same URL. A request that was in flight during the crash is sent again (see [HTTP requests](./http-client.md)). When the service calls it, the original caller still gets the answer.

`golem.Webhook.close` lets go of the webhook; `defer` it right after `Webhook.new`. For a value that another actor or a person provides, not an HTTP request, use `golem.Promise`, on which `Webhook` is built.

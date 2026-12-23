---
name: golem-store-data-blood
description: "Stores data that several Blood Golem actors (agents) share: key-value buckets with golem.Bucket, large objects in containers with golem.Container, and the cache with golem.cached. Use when the user asks about a key-value store, shared storage, blobs, object storage, uploading files or documents, caching computed values, or data that more than one actor reads, in a Blood Golem project."
---

# Shared storage in Blood

An actor's own state and files belong to it alone. For data that several actors, of any type, use, Golem has storage that the whole environment shares:

- `golem.Bucket`: values under keys, usually JSON.
- `golem.Container`: larger objects with names, read in byte ranges.
- The cache: values that may disappear, kept for a time.

## What models get wrong

- `golem.Bucket` and `golem.Container` are linear handles. Open, then `defer golem.Bucket.close(move b)` or `defer golem.Container.close(move c)`.
- Every operation fails with `golem.StorageError { reason }`; `get_json` also with `golem.BadValue`. Catch them and map them to an error type of the method.
- `Container.put`, `Container.names` and the cache functions wait, so they need `mut io` and the method needs `mut cx: golem.Cx<S>` and `golem.Cancelled`. Bucket operations and `get_range` do not wait.
- The end of `get_range(name, start, end)` is not included. A range past the end of the object fails.
- Golem's local server leaves out object names with a `/` from `names`.
- The same bucket name means the same data for every actor of the environment. Put a prefix into the name, such as `products-${shop}`.
- Another actor may see a change a little later. In recovery an actor sees the recorded answers, not today's values.

## Buckets

<!-- snippet: docs/snippets/host/src/catalog.blood#bucket -->
```blood
/// The bucket of a shop. Every actor that opens a bucket with this name, of
/// any type, sees the same keys.
fn products(shop: str) -> golem.Bucket needs { golem.Api } fails { StoreProblem } {
    golem.Bucket.open("products-${shop}") catch { e => fail store_problem(e) }
}

fn add_product(shop: str, product: Product) needs { golem.Api } fails { StoreProblem } {
    let bucket = products(shop)?
    defer golem.Bucket.close(move bucket)
    bucket.set_json(product.sku, product) catch { e => fail store_problem(e) }
}

fn find_product(shop: str, sku: str) -> Option<Product> needs { golem.Api } fails { StoreProblem } {
    let bucket = products(shop)?
    defer golem.Bucket.close(move bucket)
    bucket.get_json<Product>(sku) catch {
        golem.StorageError { reason } => fail StoreProblem { why: reason.clone() },
        golem.BadValue { reason } => fail StoreProblem { why: "not a product: ${reason}" },
    }
}
```

Also: `get`/`set` with bytes, `delete` (a missing key is fine), `has`, `keys` (sorted), `get_many`, `set_many`, `delete_many`.

## Containers

<!-- snippet: docs/snippets/host/src/catalog.blood#container -->
```blood
/// Manuals can be large, so they go into a container. `open` creates it when
/// it is missing.
fn upload(mut io: golem.Io, shop: str, sku: str, text: str) -> u64
    needs { golem.Api }
    fails { golem.Cancelled, StoreProblem }
{
    let manuals = golem.Container.open("manuals-${shop}") catch { e => fail store_problem(e) }
    defer golem.Container.close(move manuals)

    manuals.put(mut io, "${sku}.txt", std.bytes.of_str(text)) catch {
        golem.StorageError { reason } => fail StoreProblem { why: reason.clone() },
        _ => ?,
    }
    (manuals.info("${sku}.txt") catch { e => fail store_problem(e) }).size
}

fn read_part(shop: str, sku: str, start: u64, end: u64) -> str needs { golem.Api } fails { StoreProblem } {
    let manuals = golem.Container.open("manuals-${shop}") catch { e => fail store_problem(e) }
    defer golem.Container.close(move manuals)

    // `end` is not included. A range past the end of the object fails.
    let bytes = manuals.get_range("${sku}.txt", start, end) catch { e => fail store_problem(e) }
    std.text.from_utf8_lossy(bytes)
}
```

Also: `get` (whole object or `.None`), `has`, `info` (size, creation), `delete`, `delete_many`, `clear`, `copy_to`, `move_to`, `names(mut io)`, and `Container.exists(name)`, `Container.remove(name)`. `Container.open` creates a missing container.

## The cache

<!-- snippet: docs/snippets/host/src/catalog.blood#cache -->
```blood
/// The cost of shipping to a country. Computing it is slow, so the result
/// stays in the cache for an hour, for every actor. The cache may forget it
/// earlier.
fn shipping_cost(mut io: golem.Io, country: str) -> Shipping
    needs { golem.Api }
    fails { golem.Cancelled, StoreProblem }
{
    let computed = false
    let hour = std.time.seconds(3600)

    let bytes = golem.cached(mut io, "shipping-${country}", .Some(hour), { mut io =>
        computed = true
        // Stands in for a call to the carrier.
        golem.sleep(mut io, std.time.millis(50))?
        std.bytes.of_str(if country == "PT" { "450" } else { "1200" })
    }) catch {
        golem.StorageError { reason } => fail StoreProblem { why: reason.clone() },
        _ => ?,
    }

    let cents = std.text.parse_u64(std.text.from_utf8_lossy(bytes)) catch { _ => fail StoreProblem { why: "not a number" } }
    Shipping { cents, computed }
}
```

`golem.cached` runs its block only when the key is missing; other actors on the same executor who ask meanwhile wait for it. That claim lives only in memory, so actors on another executor may run the block too; keep it safe to run twice. The first call answers `computed: true`, later ones, also from other actors, `computed: false`. `cache_get`, `cache_set(mut io, key, bytes, keep)`, `cache_has` and `cache_delete` work on one key. Times above 49 days count as 49 days.

## Trying it

```shell
golem actor invoke 'Catalog("corner")' add '{ sku: "kettle", name: "Kettle", cents: 2900 }'
golem actor invoke 'Storefront("corner")' product '"kettle"'
```

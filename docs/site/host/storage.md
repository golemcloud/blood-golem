# Storage

Golem keeps storage that all agents of an environment share: buckets of small values under keys, containers of larger objects, and a cache. The state of an agent is its own; use these when several agents, of any type, work with the same data.

## A catalog in a bucket

A catalog keeps products as JSON, each under its SKU. Opening a bucket with a name that does not exist yet gives an empty one:

<!-- snippet: docs/snippets/host/src/catalog.blood#product -->
```blood
/// A product, kept as JSON under its SKU.
@derive(golem.Schema, std.Json, Eq, Show)
pub struct Product { pub sku: str, pub name: str, pub cents: u64 }
```

<!-- snippet: docs/snippets/host/src/catalog.blood#bucket -->
```blood
/// The bucket of a shop. Every agent that opens a bucket with this name, of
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

A `Catalog` agent writes, and a `Storefront` agent of the same shop reads:

```shell
golem agent invoke 'Catalog("corner")' add '{ sku: "kettle", name: "Kettle", cents: 2900 }'
golem agent invoke 'Storefront("corner")' product '"kettle"'
```

The storefront answers `{ ok: { sku: "kettle", name: "Kettle", cents: 2900 } }`.

## What a bucket offers

- `Bucket.open(name)` and `Bucket.close`. A bucket is a handle, so close it, usually with `defer`.
- `get` and `set` take bytes, `get_json<T>` and `set_json` take any `std.Json` value. `get_json` fails with `golem.BadValue` when the bytes are not a `T`.
- `delete` removes a key, and a missing key is fine. `has` tells whether a key is there.
- `keys` answers all keys, sorted. `get_many`, `set_many` and `delete_many` work on several keys:

<!-- snippet: docs/snippets/host/src/catalog.blood#many -->
```blood
fn sold_out(state: str, skus: Vec<str>) -> Vec<str> fails { StoreProblem } {
    let bucket = products(state)?
    defer golem.Bucket.close(move bucket)
    bucket.delete_many(skus) catch { e => fail store_problem(e) }
    bucket.keys() catch { e => fail store_problem(e) }
}
```

Another agent may see a change a little later. Golem records each answer of the storage in the agent's log, so an agent that recovers sees the same values as before, not the ones that are there now.

## Large objects in a container

Containers hold objects such as files or documents. `Container.open` creates the container when it is missing. Writing takes `cx.io`, because the data goes out as a stream:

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

```shell
golem agent invoke 'Catalog("corner")' upload_manual '"mug"' '"Fill with tea. Do not microwave."'
golem agent invoke 'Storefront("corner")' manual_part '"mug"' 0 13
```

The upload answers the size, `{ ok: 32 }`, and the part is `{ ok: "Fill with tea" }`. A range that goes past the end fails: `Invalid input: the byte range 20-499 is not in the blob`.

A container also has `get` for a whole object, `has`, `info` with the size and the time of creation, `delete`, `delete_many`, `clear`, `copy_to` and `move_to` for objects, and `Container.exists` and `Container.remove` for whole containers. `names(mut io)` lists the objects, sorted.

::: warning Golem's local server leaves out names with a slash
`names` does not list objects whose name contains `/` on the local server. Use other separators for names that you need to list.
:::

## The cache

The cache keeps values for a while, for every agent of the environment. `golem.cached` answers the value for a key, and runs its function only when the cache does not have it. Other agents on the same executor that ask for the key in the meantime wait for that function instead of doing the same work. Golem keeps this claim on the key only in memory, so agents on another executor may run the function as well; the function must be safe to run twice:

<!-- snippet: docs/snippets/host/src/catalog.blood#cache -->
```blood
/// The cost of shipping to a country. Computing it is slow, so the result
/// stays in the cache for an hour, for every agent. The cache may forget it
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

The first call of `golem agent invoke 'Catalog("corner")' shipping '"ES"'` answers `{ ok: { cents: 1200, computed: true } }`. The next calls answer `computed: false`, also those of another `Catalog`.

The cache may forget a value before its time is up, so it suits values that can be computed again. `golem.cache_get`, `cache_set`, `cache_has` and `cache_delete` work on single keys. A time longer than 49 days counts as 49 days.

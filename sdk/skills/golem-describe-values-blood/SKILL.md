---
name: golem-describe-values-blood
description: Chooses and describes the Blood types that actor (agent) methods of a Golem application take and return, with `@derive(golem.Schema)`, refined types as limits, the options of `@golem.Schema` and `@golem.param`, units and quantities, unions, texts with languages and binaries with media types, and explains the compile errors about them. Use when the user defines parameter, result or failure types, asks about validation, limits, units, enums, unions or JSON forms of actor values, or meets "no impl of golem.Schema" in a Blood project.
---

# Values that actors exchange, in Blood

Every parameter, result and failure of an actor method has a `golem.Schema`, which tells Golem its shape and limits. Golem checks values against it before a method runs.

## Which types can cross

- Built in: `u8`..`u64`, `i8`..`i64`, `f32`, `f64`, `bool`, `str`, `()`, `Option<T>`, `Result<T, E>`, `Vec<T>`, `Map<K, V>` with a primitive `K`, tuples of 2 to 6, `std.time.Duration`, `std.time.Timestamp`, `std.Uuid`, `std.url.Url`, `std.text.Char`, `std.Flags8<E>` (and 16, 32) of an enum with `@derive(Copy, std.BitFlags, golem.Schema)`.
- Richer ones of the SDK: `golem.Text` (a text and its language), `golem.Binary` (bytes and a media type, base64 in JSON), `golem.TextSource`, `golem.BinarySource`, `golem.Multimodal<T>`, `golem.Path`, `golem.Quantity`.
- Your structs and enums with `@derive(golem.Schema)`. A struct becomes a record, an enum without values a plain enum, any other enum a variant. Generic and recursive types work.
- Without the derive: `no impl of golem.Schema for docs_actors.Plain`. The state needs no `golem.Schema`, only `std.Json` for snapshots.

<!-- snippet: docs/snippets/actors/src/shipping.blood#variant -->
```blood
/// How long to keep a parcel. A case with one value holds it as it is, one
/// with two values holds a tuple, and one with names holds a record.
@derive(golem.Schema, Eq, Show)
pub enum Keep { Forever, Days(u16), Between(u64, u64), Until { day: str } }
```

## Refined types are limits

<!-- snippet: docs/snippets/actors/src/shipping.blood#refined -->
```blood
/// A discount in percent. Golem refuses anything above 100 before the method runs.
pub type Percent = u8 where self <= 100;

/// At most 1000 boxes. Golem checks this before the method runs.
pub type Boxes = u32 where self <= 1000;

/// Boxes go in pairs.
@derive(golem.Schema, Eq, Show)
pub struct OddBoxes { pub boxes: u32 }
```

- Golem knows comparisons with constants joined by `&&`. A rule it has no words for, such as `self % 2 == 0`, is checked only by the actor, and a refused value then fails the call as `Invalid input`. Golem 1.6.5 takes that as a failed invocation: the actor refuses every later call until `golem actor revert '<id>' --number-of-invocations 1`. Check such rules in the method and `fail`, as `OddBoxes` does.
- A refined type works directly as a field or parameter. As a result, or inside `Vec`/`Option`, it needs `impl golem.Schema` by hand (`no impl of golem.Schema for docs_actors.Percent`).
- Limits hold for results too. A method that returns a value outside them fails, and the actor is stuck as above. Check and `fail` before returning.

## Options of fields and parameters

`@golem.Schema(..)` on a field, case or type; `@golem.param.<option>(param: ..)` on a method, once per option, naming the parameter:

<!-- snippet: docs/snippets/actors/src/shipping.blood#options -->
```blood
/// What arrives at the counter.
@derive(golem.Schema, Eq, Show)
pub struct Parcel {
    /// The airport, such as `BER`.
    @golem.Schema(regex: "^[A-Z]{3}$", examples: "\"BER\"") pub to: str,
    /// Without packaging.
    @golem.Schema(unit: "kg", min: "0.1 kg", max: "30 kg") pub weight: golem.Quantity,
    /// Length, width and height in centimetres.
    @golem.Schema(length: 3) pub size: Vec<u32>,
    pub discount: Percent,
    @golem.Schema(languages: "en, de", max_length: 200) pub note: Option<golem.Text>,
    @golem.Schema(mime_types: "image/png, image/jpeg", max_length: 65536) pub photo: Option<golem.Binary>,
}
```

<!-- snippet: docs/snippets/actors/src/shipping.blood#shipping -->
```blood
/// Takes parcels at a counter: `Shipping("berlin")`.
@derive(golem.Actor)
pub service Shipping {
    fn new(office: str) -> str

    /// Describes a parcel in words.
    fn accept(office: str, parcel: Parcel, to: Destination, keep: Keep) -> str

    /// What packing costs, in cents. Boxes go in pairs.
    fn pack(office: str, boxes: Boxes, off: Percent) -> u32 fails { OddBoxes }

    /// What sending costs, in cents. The options say what Golem checks.
    @golem.param.unit(weight: "kg")
    @golem.param.max(weight: "30 kg")
    @golem.param.regex(to: "^[A-Z]{3}$")
    @golem.param.examples(to: "\"BER\"")
    fn price(office: str, weight: golem.Quantity, to: str) -> u64
}
```

- Texts: `min_length`, `max_length`, `regex` (write `^`..`$`), `languages` (on `golem.Text`). Any of them turns a `str` into Golem's text type, whose JSON is `{"text": "BER"}`, not `"BER"`, and which the CLI cannot read.
- Binaries: `mime_types`, `min_length`, `max_length` (bytes).
- Numbers and quantities: `unit`; a `golem.Quantity` must have one (`a quantity needs a unit`). `min` and `max` as `"0.1 kg"` only for quantities; limit numbers with refined types. `units` lists more allowed units; Golem does not convert between them.
- Lists: `length` for an exact number of items.
- Paths and URLs: `direction`, `kind`, `extensions`, `schemes`, `hosts`.
- For readers: `name`, `aliases`, `examples` (JSON, one per line), `deprecated`, `role`. Doc comments become descriptions.
- An option where it does not fit: `size: unit does not fit here; the options are name aliases examples deprecated role length`.

## Unions

`@golem.Schema(union: true)` on an enum: the caller sends only the value, and Golem picks the case by a rule, one per case: `prefix`, `suffix`, `contains`, `regex`, `field`, `without`, or `field` with `equals`. Otherwise: `a case of a union needs a value and one of prefix, suffix, contains, regex, field or without`.

<!-- snippet: docs/snippets/actors/src/shipping.blood#union -->
```blood
/// Where a parcel goes. The caller writes only the value, and Golem finds out
/// which case it is.
@derive(golem.Schema, Eq, Show)
@golem.Schema(union: true)
pub enum Destination {
    /// A pick-up station, such as `S1234`.
    @golem.Schema(regex: "^S[0-9]+$") Station(str),
    /// A tracking page.
    @golem.Schema(prefix: "https://") Page(str),
    @golem.Schema(field: "street") Address { street: str, city: str },
}
```

## JSON forms

Over HTTP and in reflection: 64-bit integers are strings (`"900"`), a quantity is `{"mantissa": "25", "scale": 1, "unit": "kg"}` (2.5 kg), a case without value is `"Forever"`, one with a value `{"Days": 3}`, `.None` is `null`, a union case only its value (`"S1234"` or `{"street": .., "city": ..}`). Test a type without Golem: `golem.from_json<T>(golem.to_json(v)?)? == v` in `blood test`.

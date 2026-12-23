# Values

Everything that an actor method takes, returns or fails with has a description that Golem understands, its schema. Golem checks each value against it before the method runs, the command line and HTTP read and write values by it, and other programs and language models see it as JSON Schema.

## Deriving a schema

`@derive(golem.Schema)` describes a struct or an enum:

<!-- snippet: docs/snippets/actors/src/shipping.blood#variant -->
```blood
/// How long to keep a parcel. A case with one value holds it as it is, one
/// with two values holds a tuple, and one with names holds a record.
@derive(golem.Schema, Eq, Show)
pub enum Keep { Forever, Days(u16), Between(u64, u64), Until { day: str } }
```

- A struct becomes a record with its fields.
- An enum whose cases hold nothing becomes a plain enum; any other enum a variant. A case with one value holds it as it is, one with several a tuple, and one with names a record.
- Generic types such as `Page<T>` work, and a type may contain itself through a list or an option.
- Doc comments of the type, its fields and its cases become their descriptions.

A type without the derive cannot cross: `no impl of golem.Schema for docs_actors.Plain`. The state of an actor is no such value; it needs `std.Json` only for snapshots.

## Built-in types

- Numbers `u8` to `u64`, `i8` to `i64`, `f32`, `f64`, and `bool`, `str`, `()`.
- `Option<T>`, `Result<T, E>`, `Vec<T>`, `Map<K, V>` with a primitive key, tuples of 2 to 6 items.
- `std.time.Duration`, `std.time.Timestamp`, `std.Uuid`, `std.url.Url`, `std.text.Char`.
- `std.Flags8<E>`, `std.Flags16<E>`, `std.Flags32<E>` for sets of flags, where `E` is an enum with `@derive(Copy, std.BitFlags, golem.Schema)`.
- From the SDK: `golem.Text`, a text with an optional language; `golem.Binary`, bytes with an optional media type; `golem.TextSource` and `golem.BinarySource`, the value or a URL; `golem.Multimodal<T>`, a list of pieces of different kinds; `golem.Path`; `golem.Quantity`, an exact number with a unit.

## Refined types are limits

A refined type adds a rule to a number:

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

Golem refuses an `off` of 101 before `pack` runs: `golem actor invoke 'Shipping("hamburg")' pack 4 101` ends with `numeric value at .field("off") is out of range (above maximum 100)`, and the actor goes on as before. It understands comparisons with constants, joined by `&&`.

::: warning A rule that only the actor understands stops the actor
Golem has no words for a rule such as `self % 2 == 0`. The SDK then checks it in the actor and refuses a wrong value as `Invalid input`, and Golem 1.6.5 counts that as a failed call: the actor refuses every later call until somebody runs `golem actor revert '<id>' --number-of-invocations 1`. Keep such rules out of refined types. Take the value with the limits Golem knows, check the rest in the method, and `fail` with a declared failure, as `pack` does with `OddBoxes`.
:::

A refined type works as a field or a parameter. As a result, or inside `Vec` or `Option`, it needs an `impl golem.Schema` written by hand; the compiler says `no impl of golem.Schema for docs_actors.Percent`.

Limits hold for results, too. When a method returns a value outside them, Golem fails the call and the actor stops as above. Check such a value before returning it, and fail instead.

## Options add limits and descriptions

`@golem.Schema(..)` on a field, a case or a type sets options:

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

On a method, `@golem.param.<option>(<parameter>: <value>)` sets one option for a parameter. Several attributes can name the same parameter:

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

The options, by the kind of value:

- Texts: `min_length`, `max_length`, `regex` (with `^` and `$` to match the whole text), and `languages` such as `"en, de"`.
- Binaries: `mime_types` such as `"image/png, image/jpeg"`, `min_length` and `max_length` in bytes.
- Numbers: `unit`. Use refined types for their limits.
- Quantities: `unit` (required), `units` for more allowed units, `min` and `max` such as `"30 kg"`. Golem compares only the numbers and does not convert units.
- Lists: `length`, the exact number of items.
- Paths and URLs: `direction`, `kind`, `extensions`, `schemes`, `hosts`.
- Anything: `name` (the name in Golem), `aliases`, `examples` (JSON, one per line), `deprecated` (what to use instead), `role`.

An option on a value it does not fit is refused, with the list of those that fit: `size: unit does not fit here; the options are name aliases examples deprecated role length`.

## Texts with limits are Golem's text type

A `str` with any text option travels as Golem's richer text type. Its JSON is `{"text": "BER"}` rather than `"BER"`, also for a parameter with `@golem.param.regex`. `golem.Text` is always that type and also carries a language. None of the forms tried on the command line of Golem 1.6.5 was read as such a text, so call such methods over HTTP or from another actor.

## A quantity names its unit

`golem.Quantity` is `mantissa / 10^scale` with a unit: 2.5 kg is `{ mantissa: 25, scale: 1, unit: "kg" }`, and `Quantity.parse("2.5 kg")` reads it. A field or parameter of this type must say its unit, otherwise: `a quantity needs a unit, as in @golem.Schema(unit: "kg") for a field or @golem.param.unit(name: "kg") for a parameter`. On the command line it is written `1.5 kg`.

## Unions are recognised by their value

`@golem.Schema(union: true)` makes an enum whose caller sends only the value. Each case has one rule that tells Golem which case a value belongs to:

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

The rules are `prefix`, `suffix`, `contains` and `regex` for texts, and `field`, `field` with `equals`, and `without` for records. A case without one is refused: `a case of a union needs a value and one of prefix, suffix, contains, regex, field or without`.

## JSON follows the schema

Over HTTP and in [reflection](./reflection.md), values are JSON:

- 64-bit integers are strings: `"900"`. Smaller ones are numbers.
- A quantity is `{"mantissa": "25", "scale": 1, "unit": "kg"}`.
- A case without a value is its name, `"Forever"`; one with a value is an object, `{"Days": 3}`.
- `.None` is `null`.
- A union case is only its value: `"S1234"`, or `{"street": "Main 1", "city": "Bonn"}`.

A test without Golem checks that a value survives the trip: `golem.from_json<Line>(golem.to_json(line)?)? == line`.

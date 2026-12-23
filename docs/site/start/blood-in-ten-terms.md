# Blood in ten terms

Agents for Golem are written in Blood, a young language. If you know Rust, Go or TypeScript, these ten terms are what you need to read the code in this documentation; each one builds on the terms before it.

## 1. derive and attributes

An attribute starts with `@` and stands before an item or a field. `@derive(..)` is the attribute that writes code for you, as `#[derive]` does in Rust: here comparison (`Eq`), printing (`Show`), JSON (`std.Json`) and the schema that Golem shows for the type (`golem.Schema`). Other attributes configure an item, such as `@golem.Schema(unit: "g")` on a field, or `@golem.read_only` on a method of an agent.

<!-- snippet: docs/snippets/cli/src/terms.blood#derive -->
```blood
/// A weighed item. `@derive` writes the code that compares, shows and serializes it.
@derive(golem.Schema, std.Json, Eq, Show)
pub struct Weight {
    pub item: str,
    /// `@golem.Schema(..)` is an attribute: it adds a unit to the schema that Golem shows.
    @golem.Schema(unit: "g") pub grams: u32,
}
```

## 2. service

A service declares a set of functions, without their bodies, like an interface in Go or TypeScript. Code calls it by its name, as in `Scale.weigh("tea")`, and does not know which implementation answers. In this SDK, an agent is a service with `@derive(golem.Agent)`, as on [Your first application](./first-app.md).

<!-- snippet: docs/snippets/cli/src/terms.blood#service -->
```blood
/// Something that weighs items. A service only declares what it offers.
pub service Scale {
    fn weigh(item: str) -> u32
}
```

## 3. layer

A layer implements a service. `Scale.Fixed` is one implementation of `Scale`; a real application could have another one that reads a device. The layer of an agent is usually called `Live`, as in `Shelf.Live`.

<!-- snippet: docs/snippets/cli/src/terms.blood#layer -->
```blood
/// A scale that always says 250 grams, for tests.
pub layer Scale.Fixed: Scale {
    fn weigh(item: str) -> u32 { 250 }
}
```

## 4. needs and provide

`needs { .. }` in a signature lists the services a function uses, so the compiler knows that `label` calls a scale. `provide { .. } { .. }` chooses the layers for a block of code: every call inside it that needs `Scale` goes to `Scale.Fixed`. This is dependency injection that the compiler checks: a missing layer is the error `missing_provider`.

<!-- snippet: docs/snippets/cli/src/terms.blood#needs -->
```blood
/// A label for an item. It uses whatever scale its caller provides.
pub fn label(item: str) -> str needs { Scale } {
    "${item}: ${Scale.weigh(item)} g"
}
```

<!-- snippet: docs/snippets/cli/src/terms_tests.blood#provide -->
```blood
test "a label uses the scale that the test provides" {
    provide { Scale.Fixed } {
        assert label("tea") == "tea: 250 g"
    }
}
```

A test provides test layers, and the component's `src/main.blood` provides `golem.Machine` and the agents' layers, which connect them to Golem.

## 5. fails and ?

`fails { .. }` lists the errors a function can return, and `fail` returns one. Blood has no exceptions: the compiler checks that every caller either handles the error or names it in its own `fails`. `?` after a call passes the error on, as in Rust.

<!-- snippet: docs/snippets/cli/src/terms.blood#fails -->
```blood
/// Nothing can be split into zero portions.
@derive(Eq, Show)
pub struct NoPortions { pub item: str }

/// How many grams each of `ways` portions gets.
pub fn portion(item: str, ways: u32) -> u32 needs { Scale } fails { NoPortions } {
    if ways == 0 { fail NoPortions { item: item.clone() } }
    Scale.weigh(item) / ways
}

/// A label for one portion. `?` passes a failure of `portion` on to the caller.
pub fn portion_label(item: str, ways: u32) -> str needs { Scale } fails { NoPortions } {
    "${item}: ${portion(item, ways)?} g each"
}
```

An error type is an ordinary struct or enum. When an agent method has `fails { .. }`, its callers see the error as a result: `{ error: .. }` on the command line, and status 500 over HTTP.

## 6. catch

`try { .. } catch { .. }` handles errors: each arm matches an error type, as in a `match`, and gives the value to use instead. `??` is the short form that replaces any error with one value.

<!-- snippet: docs/snippets/cli/src/terms.blood#catch -->
```blood
/// A portion, or the whole item when `ways` is zero.
pub fn portion_or_all(item: str, ways: u32) -> u32 needs { Scale } {
    try { portion(item, ways)? } catch { NoPortions { .. } => Scale.weigh(item) }
}

/// The same with `??`, which replaces any failure with a value.
pub fn portion_or_zero(item: str, ways: u32) -> u32 needs { Scale } {
    portion(item, ways) ?? 0
}
```

`catch` also follows a single call without `try`, as in `std.sys.Fs.read_text(path) catch { e => .. }`.

## 7. trap

A trap is a bug that stops the program, like a panic in Rust or Go: an overflow, a division by zero, an index out of range, or a failed `assert`. It is not an error, so no `fails` declares it and no `catch` can handle it. This function traps when `ways` is zero:

<!-- snippet: docs/snippets/cli/src/terms.blood#trap -->
```blood
/// Divides without checking: `ways == 0` traps with `division_by_zero`.
pub fn unchecked_portion(item: str, ways: u32) -> u32 needs { Scale } {
    Scale.weigh(item) / ways
}
```

`blood test` reports it as `blood trap: division_by_zero in ..unchecked_portion`. In Golem, a method that traps fails with `INTERNAL_AGENT_EXECUTION_FAILED`, and the agent stays `Failed`: every later call answers `INTERNAL_PREVIOUS_INVOCATION_FAILED` until you take the call back with `golem agent revert '<agent>' --number-of-invocations 1`. Check what can go wrong, and `fail` with an error instead.

## 8. linear

A linear value must be used up exactly once before its scope ends, usually by a call that takes it with `move`. Open files (`std.os.Fd`), tasks and streams are linear, so the compiler refuses code that forgets to close a file:

```text
[access] rejected linear_not_consumed: linear value `file` must be consumed before scope exit
```

Other values are dropped on their own, as in Rust. `move x` hands a value over, `mut x` lends it for a change, and a plain `x` lends it for reading; the call site repeats `mut` and `move`, as the signature has them.

## 9. defer and errdefer

`defer` runs a call when the block ends, on every path, as in Go; this is how code uses up a linear value on all of its paths. `errdefer` runs only when the function fails, and undoes work that would otherwise stay half done.

<!-- snippet: docs/snippets/cli/src/terms.blood#defer -->
```blood
/// Appends a label to a file. `std.os.Fd` is linear: the file must be closed on every path.
pub fn append_label(path: str, item: str) -> () needs { Scale, std.sys.Fs } fails { std.sys.IoError } {
    let file: std.os.Fd = std.sys.Fs.open(path, .Append)?
    defer std.sys.Fs.close_quiet(move file)
    std.sys.Fs.write_all(file, std.bytes.of_str("${label(item)}\n"))?
}
```

<!-- snippet: docs/snippets/cli/src/terms.blood#errdefer -->
```blood
/// Writes a label file, and deletes it again when writing fails.
pub fn write_label(path: str, item: str) -> () needs { Scale, std.sys.Fs } fails { std.sys.IoError } {
    std.sys.Fs.write(path, std.bytes.of_str(""))?
    errdefer { std.sys.Fs.remove(path) catch { _ => () } }
    append_label(path, item)?
}
```

A trap skips `defer` and `errdefer`.

## 10. refined type

A refined type is a type with a rule after `where`. The compiler accepts a plain `u32` as `Grams` only where it can prove the rule. `Grams.check(n)` answers an `Option`, and `Grams(n)` checks the rule and traps when it does not hold.

<!-- snippet: docs/snippets/cli/src/terms.blood#refined -->
```blood
/// A weight a kitchen scale can show. Making a larger one traps.
pub type Grams = u32 where self <= 5000

/// The weight of `item`, if the scale can show it.
pub fn shown(item: str) -> Option<Grams> needs { Scale } {
    Grams.check(Scale.weigh(item))
}
```

Golem sees simple rules too: when a parameter of an agent method has a type such as `Grams`, Golem refuses a value above 5000 before the method runs. A rule that Golem cannot express, such as `self % 2 == 0`, stops the agent instead; [Values](../agents/values.md) explains which rules to use.

## Learn more

Blood's own guide covers the language in depth. Run `blood guide` for an overview and `blood guide list` for its topics, such as `blood guide effects` for `needs`, `fails` and `defer`, or read it at [blood-lang.org](https://blood-lang.org).

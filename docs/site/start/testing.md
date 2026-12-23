# Testing

Most of an actor can be tested with `blood test`, natively and in seconds, without Golem: its methods, its values and whether Golem would take the component. What needs Golem itself, such as crashes, updates or HTTP routes, runs against a local server.

<!-- snippet: docs/snippets/cli/src/shelf_tests.blood#unit -->
```blood
test "a shelf counts what is put on it and taken off" {
    provide { golem.Rt, golem.raw.Raw, std.Log.Null, std.sys.Env.Empty, std.sys.MemFs } {
        provide { Shelf.Live } {
            let state = Shelf.new("pantry")
            assert Shelf.put(mut state, tea(3)) == 3
            assert Shelf.put(mut state, tea(2)) == 5
            assert Shelf.take(mut state, "tea", 4)? == 1

            let short = try { Shelf.take(mut state, "tea", 2)?; 0 } catch { Short { left, .. } => left }
            assert short == 1
            assert Shelf.find(state, "rice") == .None
        }
    }
}
```

```shell
blood test
```

```text
ok listed=0 picked=5 executed=5 passed=5 failed=0 skipped=0 refused=0
```

Tests live in files that end in `_tests.blood`, next to the code. `blood test -k shelf` runs the tests whose names contain `shelf`.

## A test calls the layer, not Golem

A test provides the actor's layer, `Shelf.Live`, and calls the methods of the service directly, with a state it made with `new`. Nothing is deployed, and no actor exists.

`golem.Rt` and `golem.raw.Raw` stand in for the Golem host, so that code that needs `golem.Api` compiles and runs. A call that would really reach Golem stops the test with `This called the host, which only a component has.`

## Each service the layer needs must be provided

In a component, `golem.Machine` connects `std.Log`, `std.sys.Env`, `std.sys.Fs` and others to Golem. In a test, provide Blood's test layers instead; the defaults of these services are not used in tests, and `blood test` refuses a test that leaves one out (`missing_provider: layer Shelf.Live needs std.sys.Env`):

- `std.Log.Null` drops log lines.
- `std.sys.Env.Empty` has no variables; `std.sys.Env.Test` has variables that the test sets.
- `std.sys.MemFs` is a file system in memory, empty at the start.

So a test can give the actor the env vars and initial files that `golem.yaml` gives it on the server:

<!-- snippet: docs/snippets/cli/src/shelf_tests.blood#machine -->
```blood
test "a shelf reads its district and its rules" {
    provide { golem.Rt, golem.raw.Raw, std.Log.Null, std.sys.MemFs, std.sys.Env.Test } {
        provide { Shelf.Live } {
            std.sys.Env.TestControl.set("SHELF_DISTRICT", "north")
            std.sys.Fs.make_dir_all("/data")?
            std.sys.Fs.write("/data/rules.txt", std.bytes.of_str("Cold items go at the bottom.\n"))?

            let state = Shelf.new("pantry")
            assert Shelf.district(state) == .Some("north")
            assert Shelf.rules(state)? == "Cold items go at the bottom.\n"
            assert Shelf.label(mut state, "tea")? == ["tea"]
            assert Shelf.label(mut state, "rice")? == ["tea", "rice"]
        }
    }
}
```

Do not provide `golem.Machine` in such tests: its services call the host.

## `golem.problems()` finds what Golem would refuse

The derivers refuse most mistakes while compiling. `golem.problems()` finds the rest, the ones that need the whole component: two actors with one name, clashing routes, Golem functions and middleware that do not fit. The template has this test in `src/main_tests.blood`; this version also prints what it finds:

<!-- snippet: docs/snippets/cli/src/main_tests.blood#problems -->
```blood
namespace docs_cli.main;

test "Golem takes this component" {
    provide { golem.Rt, golem.raw.Raw } {
        provide { golem.Machine, docs_cli.Shelf.Live, App } {
            let problems = golem.problems()
            // `blood test` shows these lines when the test fails.
            for p in problems { dbg(p.clone()) }
            assert problems == []
        }
    }
}
```

With two services called `Counter`, it fails with:

```text
fail cases=1: src/main_tests.blood:7: the actors: the name `Counter` is taken already
```

Keep the `provide` in this test equal to the one in `src/main.blood`, so that it checks the component that is deployed.

::: warning What problems() cannot see
It sees the actors that are provided, not whether `App.serve` calls each of them. An actor without its `serve` line passes this test, and `golem deploy` then refuses the component if `golem.yaml` names the actor.
:::

## Property tests check many cases

The test dependency `verify` runs a property with many generated inputs, and shrinks a failing case to a small one:

<!-- snippet: docs/snippets/cli/src/shelf_tests.blood#property -->
```blood
test "taking what was put leaves the shelf as it was" {
    provide { golem.Rt, golem.raw.Raw, std.Log.Null, std.sys.Env.Empty, std.sys.MemFs } {
        provide { Shelf.Live } {
            verify.property(seed: 7, trials: 200) { mut t =>
                let state = Shelf.new("pantry")
                let before = t.pick(1000).to_u32()
                let added = t.pick(1000).to_u32()
                let _ = Shelf.put(mut state, tea(before))
                let _ = Shelf.put(mut state, tea(added))

                let left = Shelf.take(mut state, "tea", added) catch { _ => return false }
                left == before
            }
        }
    }
}
```

`t.pick(n)` draws a number below `n`; the closure returns whether the property holds. A broken property reports the smallest failing draws and a token to replay it:

```text
property failed at trial 1 of 200: draws [0, 0] (2 draws, 8 shrink replays); seed 7; replay bt1_8_property_7_0_0
```

`blood guide testing` describes `verify` further, also model checking.

## Values survive JSON

The CLI, HTTP and other actors send values as JSON or as Golem's value trees. `golem.to_json` and `golem.from_json` use the same form, so a test can check that a type comes back unchanged:

<!-- snippet: docs/snippets/cli/src/shelf_tests.blood#json -->
```blood
test "an item reads the same from JSON as it was written" {
    let item = Item { name: "peas", count: 2, keep: .Frozen { below: -18 }, note: .Some("garden") }
    assert golem.from_json<Item>(golem.to_json(item)?)? == item
}
```

## Tests against a local server

Crash recovery, updates, HTTP routes, MCP, and calls between actors need Golem. A test script deploys and calls with the CLI, and reads `--format json`:

```shell
golem deploy --yes --reset
golem actor invoke -n 'Shelf("t")' put '{ name: "tea", count: 3, keep: { tag: "Dry" }, note: undefined }'
golem actor simulate-crash 'Shelf("t")'
golem --format json actor invoke -n 'Shelf("t")' find '"tea"'
```

The last command prints one JSON document; its field `resultJson.value` holds the typed result. `--reset` deletes the actors of earlier runs first, so do this only against a server and an application that are yours to reset.

For tests that must not touch your development server, start a server of their own on free ports with its own data folder: `golem server run --data-dir DIR --clean --router-port 0 --custom-request-port 0 --mcp-port 0 --ports-file ports.json`. Point the CLI at it with `GOLEM_BUILTIN_LOCAL_URL`, and the subdomains with a `localServer` fragment in `golem.d/`. The skill `golem-integration-test-setup`, which `golem-blood new` installs, has the complete script.

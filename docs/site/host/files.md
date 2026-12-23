# Files and the machine

Every actor has a file system of its own, and Blood's own `std.sys.Fs` reads and writes it. The same goes for `std.Log`, `std.sys.Env`, `std.sys.Clock`, `std.sys.Random` and `std.sys.Stdio`: the layers of `golem.Machine` connect them to Golem, so ordinary Blood libraries run in an actor unchanged.

## A notebook keeps its pages in files

These two Blood functions know nothing about Golem. They need `std.sys.Fs`, and any layer that provides it will do:

<!-- snippet: docs/snippets/host/src/notebook.blood#library -->
```blood
/// Where a notebook keeps its pages.
const PAGES: str = "/notes"

/// Adds a page and returns the names of all pages, sorted. Nothing here
/// mentions Golem: the same code runs in a unit test on `std.sys.MemFs`.
pub fn add_page(title: str, text: str) -> Vec<str> needs { std.sys.Fs } fails { std.sys.IoError } {
    std.sys.Fs.make_dir_all(PAGES)?
    std.sys.Fs.write("${PAGES}/${title}.txt", std.bytes.of_str(text))?

    let names = [e.name.clone() for e in std.sys.Fs.list(PAGES)?]
    names.sort()
    names
}

/// The text of a page, if there is one.
pub fn read_page(title: str) -> Option<str> needs { std.sys.Fs } fails { std.sys.IoError, std.Malformed } {
    let path = "${PAGES}/${title}.txt"
    if !std.sys.Fs.exists(path)? { return .None }
    .Some(std.sys.Fs.read_text(path)?)
}
```

An actor calls them like any other Blood function. Its layer lists the services it uses in `needs`:

<!-- snippet: docs/snippets/host/src/notebook.blood#service -->
```blood
/// Keeps notes in files of its own. Each actor has its own files, and they
/// survive restarts like the rest of its state.
@derive(golem.Actor)
pub service Notebook {
    fn new(name: str) -> str

    /// Writes a page and returns the names of all pages.
    fn write(state: str, title: str, text: str) -> Vec<str> fails { FileProblem }

    /// Reads a page.
    fn read(state: str, title: str) -> Option<str> fails { FileProblem }

    /// The file that `golem.yaml` puts into every notebook.
    fn rules(state: str) -> str fails { FileProblem }

    /// Tries to change that file, which is read-only.
    fn change_rules(state: str, text: str) -> str

    /// The owner from the environment, the time, and a random number.
    fn stamp(state: str) -> Stamp
}
```

<!-- snippet: docs/snippets/host/src/notebook.blood#live -->
```blood
pub layer Notebook.Live: Notebook needs { golem.Api, std.sys.Fs, std.sys.Env, std.sys.Clock, std.sys.Random } {
    fn new(name: str) -> str { name.clone() }

    fn write(state: str, title: str, text: str) -> Vec<str> fails { FileProblem } {
        add_page(title, text) catch { e => fail file_problem(e) }
    }

    fn read(state: str, title: str) -> Option<str> fails { FileProblem } {
        read_page(title) catch {
            std.sys.IoError { kind, path } => fail file_problem(std.sys.io(kind, path)),
            std.Malformed { .. } => fail FileProblem { why: "the page is not text" },
        }
    }

    fn rules(state: str) -> str fails { FileProblem } {
        std.sys.Fs.read_text("/config/rules.txt") catch {
            std.sys.IoError { kind, path } => fail file_problem(std.sys.io(kind, path)),
            std.Malformed { .. } => fail FileProblem { why: "the rules are not text" },
        }
    }

    fn change_rules(state: str, text: str) -> str {
        try { std.sys.Fs.write("/config/rules.txt", std.bytes.of_str(text))?; "changed" } catch {
            e => std.text.show(e)
        }
    }

    fn stamp(state: str) -> Stamp {
        let lucky = try { std.sys.Random.bytes(1)?[0] } catch { _ => 0 }
        Stamp { owner: std.sys.Env.var("NOTEBOOK_OWNER"), at: std.sys.Clock.wall(), lucky }
    }
}
```

```shell
golem actor invoke 'Notebook("ada")' write '"monday"' '"rain"'
golem actor invoke 'Notebook("ada")' write '"tuesday"' '"sun"'
golem actor invoke 'Notebook("ada")' read '"monday"'
```

The answers are `{ ok: ["monday.txt"] }`, `{ ok: ["monday.txt", "tuesday.txt"] }` and `{ ok: "rain" }`, also after a `golem actor simulate-crash 'Notebook("ada")'` between the calls.

## The same code runs in a unit test

`blood test` runs without Golem. `std.sys.MemFs` keeps the files in memory:

<!-- snippet: docs/snippets/host/src/notebook_tests.blood#test -->
```blood
test "a notebook keeps its pages in files" {
    provide { std.sys.MemFs } {
        assert add_page("monday", "rain")? == ["monday.txt"]
        assert add_page("tuesday", "sun")? == ["monday.txt", "tuesday.txt"]
        assert read_page("monday")? == .Some("rain")
        assert read_page("sunday")? == .None
    }
}
```

## `golem.Machine` provides the services

The entry point of the component provides `golem.Machine` next to the actors. It is the bundle of `golem.Log`, `golem.Stdio`, `golem.Env`, `golem.Clock`, `golem.Random` and `golem.Fs`:

<!-- snippet: docs/snippets/host/src/main.blood#machine -->
```blood
/// Golem enters the component here. `golem.Machine` connects Blood's own
/// services, such as `std.Log` and `std.sys.Fs`, to Golem.
@export("blood_dispatch")
pub fn dispatch(export: u32, state: u64, args: u32) -> u32 {
    provide { golem.Rt, golem.raw.Raw } {
        provide {
            golem.Machine,
            docs_host.Checkout.Live,
            docs_host.Airline.Live,
            docs_host.Hotel.Live,
            docs_host.TripPlanner.Live,
            docs_host.MailServer.Live,
            docs_host.Mailer.Live,
            docs_host.Expense.Live,
            docs_host.Manager.Live,
            docs_host.Parcel.Live,
            docs_host.Notebook.Live,
            docs_host.Catalog.Live,
            docs_host.Storefront.Live,
            docs_host.Thermostat.Live,
            docs_host.Summarizer.Live,
            docs_host.Editor.Live,
            docs_host.Fetcher.Live,
            docs_host.Gatekeeper.Live,
            docs_host.Ledger.Live,
            docs_host.Auditor.Live,
            docs_host.Converter.Live,
            App,
        } {
            golem.entry.dispatch(export, state, args)
        }
    }
}
```

## How files behave in an actor

- Each actor has its own files. No other actor sees them, so there are no locks: `std.sys.Fs.lock` fails.
- The files are part of the actor's durable state. They survive crashes and restarts. Snapshots and updates by snapshot of an actor that changes its files need filesystem snapshots on the server; see [State and updates](../actors/state-and-updates.md).
- Paths start at `/`, and a relative path counts from `/` as well.
- Golem refuses to create a file through a symbolic link that points to nothing.

`golem actor files 'Notebook("ada")'` lists the files of an actor, and `golem actor file-contents 'Notebook("ada")' /notes/monday.txt --output -` prints one. Without `--output`, the file is saved in the current directory.

## Files from `golem.yaml`

An actor type can start with files of the application. In `golem.yaml`, under the actor:

```yaml
agents:
  Notebook:
    env:
      NOTEBOOK_OWNER: ada
    files:
      - sourcePath: ./files/rules.txt
        targetPath: /config/rules.txt
        permissions: read-only
```

`rules` reads `/config/rules.txt`. Writing to it fails with `/config/rules.txt: Permission denied`, because it is `read-only`. A file with `read-write` can be changed by the actor.

## Environment, clock, randomness and output

- `std.sys.Env.var(name)` reads the actor's environment variables, such as `NOTEBOOK_OWNER` above. `golem.env_var` and `golem.env_vars` do the same without `std.sys.Env`.
- `std.sys.Clock.wall()` is the time, and `std.sys.Clock.now()` a monotonic clock. The time zone is always UTC.
- `std.sys.Random.bytes(n)` gives random bytes. Golem records them, so they repeat exactly when the actor recovers.
- `std.sys.Stdio` writes to standard output and standard error, which `golem actor stream` shows. There is no standard input: reading it answers 0 bytes.

`stamp` uses the first three and answers `{ owner: "ada", at: Datetime("2026-12-23T19:39:16.032100146Z"), lucky: 226 }`.

::: tip Wait with `golem.sleep`, not `std.sys.Clock.sleep`
`std.sys.Clock.sleep` is there for libraries, and holds up the actor like `golem.blocking`. In a method, `golem.sleep(mut cx.io, time)` can fail with `golem.Cancelled`, and a long wait costs nothing, because Golem suspends the actor. See [Durability](../reliability/durability.md).
:::

Logging and tracing through `std.Log` have a page of their own: [Logging and tracing](./logging-and-tracing.md).

---
name: golem-file-io-blood
description: "Reads and writes files in a Blood Golem actor (agent) with Blood's own std.sys.Fs, provisions files with golem.yaml, reads environment variables, the clock and random numbers through golem.Machine, and tests file code with std.sys.MemFs. Use when the user asks to read or write files, list directories, use initial files, read environment variables, or run an existing Blood library that uses the file system, in a Blood Golem project."
---

# Files in Blood actors

Use Blood's own `std.sys.Fs`. The layer `golem.Fs` in `golem.Machine` connects it to the actor's file system, so library code with `needs { std.sys.Fs }` runs unchanged. The same holds for `std.sys.Env` (`golem.Env`), `std.sys.Clock`, `std.sys.Random` and `std.sys.Stdio`.

## What models get wrong

- There is no Golem file API to call: write plain Blood with `std.sys.Fs.read_text`, `write`, `list`, `exists`, `make_dir_all`, `open(path, .Append)` plus `write_all`, `remove`, `rename`, `stat`.
- The actor's layer lists every service in `needs`, such as `needs { golem.Api, std.sys.Fs, std.sys.Env }`, and the entry point provides `golem.Machine`, as a new application does.
- Each actor has its own files. They are part of its durable state and survive crashes. Snapshots, and updates by snapshot, of an actor that changes its files need filesystem snapshots on the server. Other actors never see them; share data through storage instead (load `golem-store-data-blood`).
- Paths start at `/`; relative paths count from `/`. `lock` fails, because nothing else can use the files.
- `std.sys.Fs.read_text` fails with `std.sys.IoError` or `std.Malformed`; catch both.
- A file from `golem.yaml` with `permissions: read-only` refuses writes: `/config/rules.txt: Permission denied`.
- `std.sys.Random.bytes` and the clock are recorded and repeat exactly in recovery. The time zone is UTC. There is no standard input.

## Library code and its test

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

`blood test` runs this without Golem, on files in memory.

## Files and environment from `golem.yaml`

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

`std.sys.Env.var("NOTEBOOK_OWNER")` answers `.Some("ada")`; `golem.env_var(name)` works without `std.sys.Env`.

## Looking at the files of an actor

```shell
golem actor files 'Notebook("ada")'
golem actor file-contents 'Notebook("ada")' /notes/monday.txt --output -
```

Without `--output`, `file-contents` saves the file in the current directory.

---
name: golem-add-initial-files
description: "Puts files into the file system of every Blood agent of a type with files in golem.yaml, and reads them with std.sys.Fs. Use when an agent needs a config file, a data file, templates, a model or static content at start, or when asked to ship, mount or provision files for agents."
---

# Initial files for Blood agents

`golem.yaml` can copy files into the file system of every agent of a type. Golem uploads them during `golem deploy`, and each new agent starts with them.

```yaml
agents:
  Shelf:
    files:
      - sourcePath: ./files/rules.txt       # relative to golem.yaml
        targetPath: /data/rules.txt         # absolute, inside the agent
        permissions: read-only              # the default; or read-write
```

The agent reads them with `std.sys.Fs`, like any file. The layer needs `std.sys.Fs`, and `golem.Machine` must be provided in `src/main.blood`:

<!-- snippet: docs/snippets/cli/src/live.blood#env-and-files -->
```blood
fn district(state: Stock) -> Option<str> { std.sys.Env.var("SHELF_DISTRICT") }

fn rules(state: Stock) -> str fails { Broken } { read_text("/data/rules.txt")? }
```

`read_text` there is a helper of the example that turns `std.sys.IoError` into the agent's own failure.

## Rules

- A `sourcePath` can also be a folder, whose files are copied with their paths below `targetPath`, or an `https://` URL of one file.
- Two entries with the same `targetPath` fail the deployment with `Found duplicated IFS targets: /data/rules.txt`. The same source file twice (once alone, once inside a folder) fails with `Found conflicting archive mapping for source`.
- An agent that exists already keeps its files; only agents created after the deployment get new ones. Recreate old agents with `golem deploy --yes --redeploy-agents` when needed.
- `golem agent files` shows initial files as `ro` (read-only). The files an agent writes itself, such as `/shelf/labels.txt`, are `rw` and are not initial files.

## Checking

```shell
golem agent files 'Shelf("pantry")' /data
golem agent file-contents 'Shelf("pantry")' /data/rules.txt --output -
```

Load `golem-view-agent-files` for more. In `blood test` there are no initial files: write them into `std.sys.MemFs` at the start of the test.

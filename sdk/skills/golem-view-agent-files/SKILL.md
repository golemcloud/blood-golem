---
name: golem-view-agent-files
description: "Lists and downloads the files in a Golem agent's file system with golem agent files and golem agent file-contents. Use when asked what files an agent has, to read, inspect or download a file an agent wrote, or to check that initial files from golem.yaml arrived."
---

# Viewing an agent's files

Each agent has its own file system. A Blood agent writes it through `std.sys.Fs` (with `golem.Machine` provided in `src/main.blood`), and `golem.yaml` can put initial files into it (load `golem-add-initial-files`).

```shell
golem agent files 'Shelf("pantry")'              # the root, /
golem agent files 'Shelf("pantry")' /shelf
```

The table shows name, kind (`file`, `directory`), permissions (`rw`, or read-only for initial files), size and time.

Download one file:

```shell
golem agent file-contents 'Shelf("pantry")' /shelf/labels.txt                 # saves labels.txt next to golem.yaml
golem agent file-contents 'Shelf("pantry")' /shelf/labels.txt --output -      # prints it
golem agent file-contents 'Shelf("pantry")' /data/rules.txt --output rules.txt
```

The path is absolute inside the agent. Progress messages go to stderr, so `--output -` can be piped.

Both commands read; they do not change the agent. Writing files from outside is not possible: change them through a method of the agent.

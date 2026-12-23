---
name: golem-view-agent-files
description: "Lists and downloads the files in a Golem actor's (agent's) file system with golem actor files and golem actor file-contents. Use when asked what files an actor has, to read, inspect or download a file an actor wrote, or to check that initial files from golem.yaml arrived."
---

# Viewing an actor's files

Each actor has its own file system. A Blood actor writes it through `std.sys.Fs` (with `golem.Machine` provided in `src/main.blood`), and `golem.yaml` can put initial files into it (load `golem-add-initial-files`).

```shell
golem actor files 'Shelf("pantry")'              # the root, /
golem actor files 'Shelf("pantry")' /shelf
```

The table shows name, kind (`file`, `directory`), permissions (`rw`, or read-only for initial files), size and time.

Download one file:

```shell
golem actor file-contents 'Shelf("pantry")' /shelf/labels.txt                 # saves labels.txt next to golem.yaml
golem actor file-contents 'Shelf("pantry")' /shelf/labels.txt --output -      # prints it
golem actor file-contents 'Shelf("pantry")' /data/rules.txt --output rules.txt
```

The path is absolute inside the actor. Progress messages go to stderr, so `--output -` can be piped.

Both commands read; they do not change the actor. Writing files from outside is not possible: change them through a method of the actor.

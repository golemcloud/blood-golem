# Skills for coding agents

The SDK comes with skills: short instructions that a coding agent, such as Claude Code or Amp, loads when a task needs them. They tell the coding agent how to use each feature of Golem in Blood, and what it would otherwise get wrong, since neither Blood nor this SDK is in its training data.

## A skill is a folder with a SKILL.md

Each skill is a folder with a file `SKILL.md`. Its frontmatter has a `name` and a `description`, and the coding agent reads the descriptions to pick the skill that fits the task. The rest of the file is the instruction, with code that is compiled and tested in the SDK's repository.

The skills cover the same ground as the official Golem skills for Rust, Go and MoonBit. A skill about one language keeps its official name with the ending `-blood`, such as `golem-add-agent-blood`. A skill that is the same for every language, such as `golem-deploy`, keeps its name.

## `golem-blood` installs them into the application

`blood run .golem-blood.blood -- new` puts the skills into the new application, and two commands renew them later:

| Command | What it does with the skills |
| --- | --- |
| `golem-blood new DIR` | Copies every skill of the SDK to `DIR/.agents/skills/NAME`. |
| `blood run .golem-blood.blood -- skills` | Copies the skills of the SDK version in `package.lock` again. |
| `blood run .golem-blood.blood -- update TAG` | Moves the application to another release of the SDK, and then copies its skills. |

Each copy writes the files of a skill over those of the same name, and leaves other files and folders in `.agents/skills` alone. So a skill or a file of your own survives, but a change to a file of the SDK is lost at the next `skills` or `update`: give your version another name. A file that a later release of a skill no longer has stays.

Claude Code looks for skills in `.claude/skills`. When there is nothing at `.claude/skills`, `golem-blood` creates a link there to `../.agents/skills`, so both kinds of coding agents find the same files. When something else is there, it says so.

The `AGENTS.md` of a new application tells a coding agent to read the skill that fits before it uses a feature of Golem, and to run `blood guide` before it writes Blood.

## The skills in this version

This list is read from the SDK when the site is built:

<SkillList />

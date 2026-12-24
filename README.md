<h1><img src="docs/src/assets/mark.png" alt="" width="50" align="absmiddle">&nbsp;&nbsp;Worktree Sync</h1>

[![Docs](https://img.shields.io/badge/docs-ichelema.github.io%2Fwt-007ec6?style=for-the-badge&logo=gitbook)](https://ichelema.github.io/wt/)
[![License: MIT](https://img.shields.io/badge/license-MIT-007ec6?style=for-the-badge)](LICENSE)
[![Gem Version](https://img.shields.io/gem/v/wt-sync?style=for-the-badge&logo=rubygems&color=44cc11)](https://rubygems.org/gems/wt-sync)
[![Ruby >= 4.0](https://img.shields.io/badge/ruby-%3E%3D%204.0-CC342D?style=for-the-badge&logo=ruby)](https://www.ruby-lang.org/)
[![Unison 2.54.0](https://img.shields.io/badge/unison-2.54.0-97ca00?style=for-the-badge)](https://github.com/bcpierce00/unison)

wt extends `git worktree`: it keeps the context files of AI agents that Git does not track, such as `CLAUDE.md`, `handoff.md`, and `memory/`, in sync between the main worktree and the linked ones. Each worktree holds real copies, not links, and [Unison](https://github.com/bcpierce00/unison) carries the changes in both directions.

## Features

- Gives the shared files to a new worktree as soon as `git worktree add` creates it.
- Merges text changed on both sides. A conflict keeps both versions and never overwrites one.
- Saves a version of the shared files at every synchronization that finds a change.
- Runs by itself in Claude Code, with hooks, and teaches the agent the rules, with a skill.

## Requirements

- Ruby 4.0 or newer.
- Git and Unison.

Tested with Ruby 4.0.7, Git 2.56.1, Unison 2.54.0, and Claude Code 2.1.357, on Linux only.

## Setup

To install _with_ security, run:

```sh
# 💡 Skip this line if you already have the public certificate installed.
gem cert --add <(curl --compressed --location https://ichelema.it/gems.pem)
gem install wt-sync --trust-policy HighSecurity
```

To install _without_ security, run:

```sh
gem install wt-sync
```

The gem is `wt-sync`, the command is `wt`: the gem named `wt` is another project. After an upgrade, run `wt init` again in each repository.

## Usage

In a Git repository that does not track the shared files:

```sh
wt init
git worktree add .claude/worktrees/feature -b feature
```

After a change, in any worktree:

```sh
wt sync --all
```

### Shared paths

The default paths are `CLAUDE.md`, `handoff.md`, and `memory`. To change them:

```sh
wt track .claude/rules
wt untrack handoff.md
```

### Conflicts

`wt sync` exits with 10 when it cannot merge a file. In the main worktree, add `--worktree <path>` to `wt diff` and `wt resolve`:

```sh
wt conflicts
wt diff handoff.md
wt resolve handoff.md --manual          # write copies of the versions to merge
wt resolve handoff.md --apply merged.md # write the merged file to both sides
```

### Claude Code hooks

The hooks synchronize at the start of a session, at the end of a turn, and before `git worktree remove`:

```sh
wt hooks install         # for every repository
wt hooks install --local # for this repository only
```

### Agent skill

The [`wt` skill](skills/wt/SKILL.md) tells the agent when to synchronize and how to resolve a conflict without losing a version. To add it to Claude Code for every repository, run:

```sh
curl --fail --location --create-dirs --output ~/.claude/skills/wt/SKILL.md \
  https://raw.githubusercontent.com/ichelema/wt/master/skills/wt/SKILL.md
```

To add it to one repository only, run this in the main worktree, and wt shares it with the others:

```sh
curl --fail --location --create-dirs --output .claude/skills/wt/SKILL.md \
  https://raw.githubusercontent.com/ichelema/wt/master/skills/wt/SKILL.md
wt track .claude/skills/wt
wt sync --all
```

Claude Code loads the skill when a task needs it. You can also call it with `/wt`.

## Commands

| Command | Does |
| --- | --- |
| [init](https://ichelema.github.io/wt/commands/init/), [doctor](https://ichelema.github.io/wt/commands/doctor/) | set up a repository, and check the setup |
| [sync](https://ichelema.github.io/wt/commands/sync/), [status](https://ichelema.github.io/wt/commands/status/) | synchronize, and show the last results and the pending changes |
| [list](https://ichelema.github.io/wt/commands/list/), [attach](https://ichelema.github.io/wt/commands/attach/), [remove](https://ichelema.github.io/wt/commands/remove/) | list, register, and remove the worktrees |
| [tracked](https://ichelema.github.io/wt/commands/tracked/), [track](https://ichelema.github.io/wt/commands/track/), [untrack](https://ichelema.github.io/wt/commands/untrack/), [config](https://ichelema.github.io/wt/commands/config/) | show and change the shared paths and the configuration |
| [conflicts](https://ichelema.github.io/wt/commands/conflicts/), [diff](https://ichelema.github.io/wt/commands/diff/), [resolve](https://ichelema.github.io/wt/commands/resolve/) | list, compare, and resolve the conflicts |
| [log](https://ichelema.github.io/wt/commands/log/), [compact](https://ichelema.github.io/wt/commands/compact/) | show the history and the saved versions, and reduce their space |
| [hooks](https://ichelema.github.io/wt/commands/hooks/) | install the Claude Code hooks |

## Limits

- The hooks see only a `git worktree remove` that Claude Code runs with its Bash tool. In a terminal, use `wt remove <path>`: Git deletes the ignored files without a warning.
- wt cannot lock an editor out: a write to a file at the moment Unison replaces it can be lost.
- The shared files and their saved versions stay on one machine. Nothing carries them to another clone.

## Development

To contribute, run:

```sh
git clone https://github.com/ichelema/wt.git
cd wt
bundle install
```

To test and to check the style, run:

```sh
bin/ptest --coverage
bundle exec rubocop
```

To install the gem from the checkout, run:

```sh
gem build wt-sync.gemspec
gem install --local wt-sync-*.gem
```

## [Documentation](https://ichelema.github.io/wt/)

## [License](LICENSE)

## [Versions](CHANGELOG.md)

## Credits

- Built on [Unison](https://github.com/bcpierce00/unison) by Benjamin C. Pierce and contributors.
- Engineered by [Michele Boscolo](https://github.com/ichelema).

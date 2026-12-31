---
title: wt
description: Keep the untracked context files of AI agents in sync across Git worktrees.
head:
  - tag: title
    content: 'wt: worktree sync'
---

<p class="wt-lead">wt keeps the context files of AI agents <strong>in sync across Git worktrees</strong>.</p>

A new worktree starts without the files that Git does not track, such as `CLAUDE.md`, `handoff.md`
and `memory/`. wt copies them to every worktree and carries each change in both directions, with
[Unison](https://github.com/bcpierce00/unison). It merges text changed on both sides, and a conflict
never overwrites a version.

![Terminal: wt init sets up the repository, git worktree add creates a worktree that already holds the shared files, and wt sync carries a change of handoff.md back to the main worktree.](../../assets/demos/overview.svg)

## Install

wt needs Git and Unison. It is tested on Linux. It comes as a gem and as a binary: install one of them.

### Gem

The gem needs Ruby 4.0 or later.

```sh
gem install wt-sync
```

### Binary

The binary runs without Ruby. It needs Linux x86-64 with glibc 2.38 or later, such as Ubuntu 24.04,
Debian 13 or Fedora. This command downloads it with `curl`, checks it and puts it in `~/.local/bin`:

```sh
curl --fail --location --remote-name-all \
  https://github.com/ichelema/wt/releases/latest/download/wt-linux-x86_64.tar.gz \
  https://github.com/ichelema/wt/releases/latest/download/wt-linux-x86_64.tar.gz.sha256 &&
  sha256sum --check wt-linux-x86_64.tar.gz.sha256 &&
  mkdir -p ~/.local/bin &&
  tar -xzf wt-linux-x86_64.tar.gz -C ~/.local/bin wt &&
  rm wt-linux-x86_64.tar.gz wt-linux-x86_64.tar.gz.sha256 &&
  ~/.local/bin/wt version
```

`~/.local/bin` must be in your `PATH`. If your shell does not find `wt`, log in again: Ubuntu and Debian
add the folder at login when it exists. If that is not enough, add it in the startup file of your shell.

To update wt, run the same command again.

## Quick start

In a Git repository that does not track the shared files:

```sh
wt init
git worktree add .claude/worktrees/feature -b feature
```

The new worktree receives the shared files at once. After a change, in any worktree:

```sh
wt sync --all
```

With Claude Code, [hooks](./hooks/) run this command for you:

```sh
wt hooks install
```

`wt doctor` checks the whole setup. It also warns when another program named `wt`, such as
worktrunk, comes first in the `PATH`.

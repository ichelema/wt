---
title: wt
description: Keep the untracked context files of AI agents in sync across Git worktrees.
tableOfContents: false
head:
  - tag: title
    content: 'wt: worktree sync'
---

<p class="wt-lead">wt keeps the context files of AI agents <strong>in sync across Git worktrees</strong>.</p>

A new worktree starts without the files that Git does not track, such as `CLAUDE.md`, `handoff.md`
and `memory/`. wt copies them to every worktree and carries each change in both directions, with
[Unison](https://github.com/bcpierce00/unison). It merges text changed on both sides, and a conflict
never overwrites a version.

![Terminal: wt init sets up the repository, git worktree add creates a worktree that already holds the shared files, and wt sync carries a change of handoff.md back to the main worktree.](../../assets/demo.svg)

## Install

wt needs Ruby 4.0 or later, Git and Unison. It is tested on Linux.

```sh
git clone https://github.com/ichelema/wt.git
cd wt
gem build wt-sync.gemspec
gem install --local wt-sync-*.gem
```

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

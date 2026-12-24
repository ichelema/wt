---
title: Hooks
description: The Git hook and the Claude Code hooks that run wt for you.
---

## Git

`wt init` installs a `post-checkout` hook. `git worktree add` runs it, so a new worktree receives the
shared files at once. When the repository already has that hook, or sets `core.hooksPath`, wt prints
the line to add by hand.

## Claude Code

```sh
wt hooks install
```

The command writes three hooks in `~/.claude/settings.json`. With `--local` it writes them in
`.claude/settings.local.json` of the main worktree, for this repository only.

| Hook | What it does |
| --- | --- |
| `SessionStart` | Synchronize every worktree when a session starts. |
| `PreToolUse` | Synchronize before `git worktree remove`, and block it when that fails. |
| `Stop` | Synchronize at the end of a turn, and report a new conflict to the agent. |

The hooks do not see a removal outside the Bash tool of Claude Code. In a terminal, use
`wt remove <path>`.

## Instructions for the agent

The README has a
[section to copy into `CLAUDE.md`](https://github.com/ichelema/wt#shared-context-and-worktree-protocol).
It tells the agent when to synchronize and how to resolve a conflict.

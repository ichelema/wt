---
title: Commands
description: Every command of wt and its exit codes.
---

`wt help <command>` shows the options and the details of a command.

## Set up

| Command | What it does |
| --- | --- |
| `wt init` | Set up wt in the repository. |
| `wt doctor` | Check the dependencies, the configuration and the hooks. |
| `wt config show` | Show the configuration. `edit` changes it, `validate` checks it. |
| `wt tracked` | List the shared paths. |
| `wt track <path>` | Add a shared path. |
| `wt untrack <path>` | Take a path out of the shared ones, and keep its files. |
| `wt hooks install` | Write the hooks of Claude Code. |

## Synchronize

| Command | What it does |
| --- | --- |
| `wt sync` | Synchronize the current worktree with the main one. |
| `wt sync --all` | Synchronize every worktree, until all hold the same files. |
| `wt sync --dry-run` | Show the pending changes, and write nothing. |
| `wt attach [<path>]` | Register a worktree that wt does not know yet, and synchronize it. |
| `wt remove <path>` | Synchronize a worktree, then remove it with Git. |

## Inspect

| Command | What it does |
| --- | --- |
| `wt status` | Show the last results and the pending changes. |
| `wt list` | List the worktrees and their last results. |
| `wt log` | Show the history of the synchronizations. |
| `wt log <file>` | Show the saved versions of a shared file. |
| `wt compact` | Reduce the space of the saved versions. `--clear` deletes them. |

## Resolve

| Command | What it does |
| --- | --- |
| `wt conflicts` | List the open conflicts. |
| `wt diff <file>` | Show what each side changed. |
| `wt resolve <file>` | Close a conflict. See [Conflicts](../conflicts/). |

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Success. |
| `10` | A conflict to resolve, or a worktree to attach. |
| `11` | Another wt holds the lock, or a file kept changing. Run the command again. |
| `20` | Error: the message says what to fix. |
| `64` | Invalid command line. |
| `130` | Interrupted by Ctrl-C. |

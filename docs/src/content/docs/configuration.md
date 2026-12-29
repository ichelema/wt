---
title: Configuration
description: The configuration file of wt, the rules on shared paths and the saved versions.
---

Each repository has one configuration for all its worktrees, `.git/unison/config.yml`. `wt init`
writes these defaults:

```yaml
version: 1
paths:
  - CLAUDE.md
  - handoff.md
  - memory
max_passes: 5
lock_timeout_seconds: 30
auto_merge_text: true
```

| Key | Meaning |
| --- | --- |
| `paths` | The shared files and directories. |
| `max_passes` | How many passes `wt sync --all` makes before it gives up. |
| `lock_timeout_seconds` | How long wt waits for another wt to finish. |
| `auto_merge_text` | Merge text changed on both sides. With `false` it is a conflict. |

Write each `key: value` on a line of its own. wt refuses any other form of the file: braces around the
keys, `? key`, a tag or an anchor on a key, a repeated key and a second YAML document. Indent with
spaces the lines of a list in brackets that goes on below:

```yaml
paths: [
  CLAUDE.md,
  memory
]
```

## Shared paths

```sh
wt track .claude/skills
wt untrack handoff.md
wt sync --all
```

- A path is relative to the root of the repository.
- Git must not track it. Take it out of Git first, with `git rm -r --cached -- <path>` and a commit.
- It cannot be a symbolic link, or contain a worktree. With worktrees in `.claude/worktrees/`, share
  `.claude/skills`, not `.claude`.

wt lists the shared paths in `.git/info/exclude`, so `git status` does not show them.

## Saved versions

Git does not keep the history of the shared files, so wt saves a version at every synchronization
that finds a change:

```sh
wt log handoff.md
```

The versions stay in `.git/unison/history.git`, on this machine only. `wt compact` packs them, and
`wt compact --clear` deletes them all.

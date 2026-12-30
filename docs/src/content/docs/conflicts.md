---
title: Conflicts
description: When wt merges, when it stops, and how to resolve a conflict.
---

When a text file changed on both sides, wt runs a three-way merge. A clean merge goes to
both sides. Otherwise wt leaves both versions as they are and exits with `10`.

These changes are a conflict:

- both sides changed the same lines;
- both sides changed a file that is not UTF-8 text;
- the merge breaks the syntax of a JSON or YAML file;
- wt has no common version to start from.

A symbolic link is synchronized as a link, never merged: a change on both sides is a conflict. A
special file (FIFO, socket, device) inside a shared directory stops wt with `20`.

## Resolve a conflict

In the main worktree, add `--worktree <path>` to `wt diff` and `wt resolve`.

1. Find the conflict, and see what each side changed:

   ```sh
   wt conflicts
   wt diff handoff.md
   ```

2. Write working copies of the versions. wt prints their paths:

   ```sh
   wt resolve handoff.md --manual
   ```

3. Write the merged text to a new file, and apply it to both sides:

   ```sh
   wt resolve handoff.md --apply merged.md
   ```

A `[RESOLVED]` line means that the conflict is closed.

## Keep one side

After `--manual`, you can take one version as it is:

| Option | Version |
| --- | --- |
| `--root` | The one of the main worktree. |
| `--local` | The one of the linked worktree. |

When that side deleted the file, the option deletes it on the other side too. The replaced version
stays in `.git/unison/conflicts/` until you run [`wt prune`](../commands/prune/).

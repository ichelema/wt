---
title: wt status
description: "Show the last result of each worktree and the changes that wait for a synchronization."
---

Show the last result of each worktree and the changes that wait for a synchronization.

<figure>

![wt status shows a pending change of handoff.md, and nothing to synchronize after wt sync --all.](../../../assets/demos/status.svg)

<figcaption>A change waits, and disappears after the synchronization</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt status                                     # Every worktree
wt status --worktree .claude/worktrees/auth   # One worktree
wt status --quiet                             # Only conflicts and errors
wt status --json                              # The status as JSON
```

</div>

It writes nothing in the shared files. It exits with `10` when a conflict is open or a worktree waits
for [`wt attach`](../attach/).

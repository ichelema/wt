---
title: wt diff
description: "Show what the main worktree and a linked worktree changed in a conflict."
---

Show what the main worktree and a linked worktree changed in a conflict.

<figure>

![wt diff handoff.md prints two diffs, one for the main worktree and one for the linked worktree.](../../../assets/demos/diff.svg)

<figcaption>The change of each side, from their common version</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt diff handoff.md                                     # From the linked worktree of the conflict
wt diff handoff.md --worktree .claude/worktrees/auth   # From the main worktree
```

</div>

It only reads. To write the merged file, start from the copies of
[`wt resolve --manual`](../resolve/).

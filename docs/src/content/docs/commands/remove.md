---
title: wt remove
description: "Synchronize a linked worktree, then remove it with Git."
---

Synchronize a linked worktree, then remove it with Git.

<figure>

![A note is added in the worktree, wt remove deletes the worktree, and the note is in the handoff.md of the main worktree.](../../../assets/demos/remove.svg)

<figcaption>The last note of the worktree reaches the main one before the removal</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt remove .claude/worktrees/auth           # Synchronize the worktree and remove it
wt remove .claude/worktrees/auth --quiet   # Print only conflicts and errors
```

</div>

A conflict or an error stops the removal. So does Git, when the worktree has changed or untracked
files. The branch stays.

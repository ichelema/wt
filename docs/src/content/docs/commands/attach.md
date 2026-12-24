---
title: wt attach
description: "Register a linked worktree and synchronize it with the main one."
---

Register a linked worktree and synchronize it with the main one.

<figure>

![wt attach registers a worktree created before wt init, which then holds the shared files.](../../../assets/demos/attach.svg)

<figcaption>A worktree older than wt receives the shared files</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt attach                          # The current worktree
wt attach .claude/worktrees/auth   # Another worktree
```

</div>

`git worktree add` runs it for you, through the hook. You need it for a worktree that wt does not know
and that already holds shared files of its own.

The first synchronization deletes nothing. It copies a file that only one side has, and reports a
file that differs as a [conflict](../../conflicts/).

---
title: wt list
description: "List the worktrees, with their branch and their last result."
---

List the worktrees, with their branch and their last result.

<figure>

![wt list prints the main worktree and two linked worktrees with their branches and last results.](../../../assets/demos/list.svg)

<figcaption>The main worktree first, then the linked ones</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt list   # Every worktree of the repository
```

</div>

It reads only Git and the state of wt, so it does not tell the pending changes. For those, use
[`wt status`](../status/).

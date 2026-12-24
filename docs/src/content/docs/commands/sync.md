---
title: wt sync
description: "Synchronize the shared files between the main worktree and the linked ones, in both directions."
---

Synchronize the shared files between the main worktree and the linked ones, in both directions.

<figure>

![A file changes in the main worktree and another in the linked one. wt sync --dry-run lists the pending changes, and wt sync --all carries them to both sides.](../../../assets/demos/sync.svg)

<figcaption>Each side changes a file, and both receive the two changes</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt sync                 # Synchronize the current worktree with the main one
wt sync --all           # Synchronize every worktree, until all hold the same files
wt sync --dry-run       # Show the pending changes, and write nothing
wt sync --all --quiet   # Print only conflicts and errors
wt sync --all --json    # Print the result as JSON
```

</div>

In the main worktree, `wt sync` is the same as `wt sync --all`. When both sides changed the same text
file, wt merges it. When it cannot, it reports a [conflict](../../conflicts/) and exits with `10`.

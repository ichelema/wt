---
title: wt log
description: "Show the history of the synchronizations, or the saved versions of a shared file."
---

Show the history of the synchronizations, or the saved versions of a shared file.

<figure>

![wt log lists the synchronizations with the changed files, and wt log handoff.md shows each saved version as a diff.](../../../assets/demos/log.svg)

<figcaption>What each synchronization changed, then the versions of one file</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt log              # The synchronizations of every worktree
wt log handoff.md   # The versions of a file, as diffs
wt log memory       # The versions of every file in a directory
```

</div>

The oldest entry comes first, and the removed worktrees are there too. A synchronization that changed
nothing leaves no entry.

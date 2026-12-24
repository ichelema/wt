---
title: wt untrack
description: "Take a path out of the shared ones, and keep its files."
---

Take a path out of the shared ones, and keep its files.

<figure>

![wt untrack takes handoff.md out of the shared paths, ls finds the file in both worktrees, and wt tracked no longer lists it.](../../../assets/demos/untrack.svg)

<figcaption>The path leaves the list, and its files stay in both worktrees</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt untrack handoff.md       # Stop sharing a file
wt untrack .claude/skills   # Stop sharing a directory
```

</div>

Git shows the files again, and `git worktree remove` refuses a worktree that holds them. A path with an
open conflict cannot leave. Nor can the last path of the list.

---
title: wt conflicts
description: "List the open conflicts, with their id, worktree and file."
---

List the open conflicts, with their id, worktree and file.

<figure>

![wt sync --all reports a conflict on handoff.md, and wt conflicts lists it.](../../../assets/demos/conflicts.svg)

<figcaption>Two worktrees write the same line, and wt keeps both versions</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt conflicts                                     # The current worktree, or every one from the main worktree
wt conflicts --all                               # Every worktree
wt conflicts --worktree .claude/worktrees/auth   # One worktree
wt conflicts --json                              # The list as JSON
```

</div>

The next step is [`wt diff`](../diff/) or [`wt resolve`](../resolve/).

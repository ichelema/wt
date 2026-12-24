---
title: wt resolve
description: "Close a conflict: write one version of the file on both sides."
---

Close a conflict: write one version of the file on both sides.

<figure>

![wt resolve --manual prints the paths of the versions, and wt resolve --apply writes the merged file and closes the conflict.](../../../assets/demos/resolve.svg)

<figcaption>Reading the versions, then applying the merged file</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt resolve handoff.md                     # Show the conflict and the possible actions
wt resolve handoff.md --manual            # Write copies of the versions to read
wt resolve handoff.md --apply merged.md   # Write the merged file on both sides
wt resolve handoff.md --root              # Keep the version of the main worktree
wt resolve handoff.md --local             # Keep the version of the linked worktree
```

</div>

In the main worktree, add `--worktree <path>`. `--apply`, `--root` and `--local` write nothing until
`--manual` has shown the current versions. The steps are in [Conflicts](../../conflicts/).

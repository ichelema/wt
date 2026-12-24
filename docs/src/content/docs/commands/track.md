---
title: wt track
description: "Add a file or a directory to the shared paths."
---

Add a file or a directory to the shared paths.

<figure>

![wt track adds .claude/skills, and wt sync --all copies it to the worktree.](../../../assets/demos/track.svg)

<figcaption>Sharing the skills of the project with every worktree</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt track .claude/skills   # Share a directory
wt track AGENTS.md        # Share a file, even one that does not exist yet
```

</div>

Then run `wt sync --all`, to bring the path to every worktree. The rules on the paths are in
[Configuration](../../configuration/#shared-paths).

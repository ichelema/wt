---
title: wt compact
description: "Reduce the space of the saved versions, or delete them."
---

Reduce the space of the saved versions, or delete them.

<figure>

![wt compact prints the space before and after, and wt log counts the same versions.](../../../assets/demos/compact.svg)

<figcaption>The same versions in less space</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt compact           # Pack the versions, without losing any
wt compact --clear   # Delete every saved version
```

</div>

wt never compacts by itself. `--clear` does not delete the copies in the backups and in the conflicts,
below `.git/unison/`. [`wt prune`](../prune/) deletes the ones of the closed conflicts.

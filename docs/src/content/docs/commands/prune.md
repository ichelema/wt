---
title: wt prune
description: "Delete the closed conflicts and the copies that wt set aside."
---

Delete the closed conflicts and the copies that wt set aside.

## Examples

<div class="wt-examples">

```sh
wt prune --dry-run   # Show what it would delete
wt prune             # Delete it
```

</div>

wt keeps copies of the shared files below `.git/unison/`, and never prunes them by itself. A deleted copy
may be the only one left: look at the list of `--dry-run` first.

| Deleted | Holds |
| --- | --- |
| `conflicts/<id>` of a closed conflict | Its versions, and the working copies of `wt resolve --manual`. |
| `state/kept/` | Files that a worktree deleted before Git removed it. |
| `state/merge-leftovers/` | Temporary files of an interrupted synchronization. |

An open [conflict](../../conflicts/) stays, also when its worktree is gone.

To forget a text, run `wt sync --all`, `wt prune` and [`wt compact --clear`](../compact/). Copies may still
be in the backups of Unison, in `.git/unison/pairs/`, and in the open conflicts.

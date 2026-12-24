---
title: Exit codes
description: What the exit code of a wt command means.
---

| Code | Meaning |
| --- | --- |
| `0` | Success. |
| `10` | A conflict to resolve, or a worktree to attach. |
| `11` | Another wt holds the lock, or a file kept changing. Run the command again. |
| `20` | Error: the message says what to fix. |
| `64` | Invalid command line. |
| `130` | Interrupted by Ctrl-C. |

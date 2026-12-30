---
name: wt
description: Keep the shared, untracked context files of AI agents (CLAUDE.md, handoff.md, memory/ and the other paths of `wt tracked`) in sync across Git worktrees with the wt command. Use it in a repository set up with `wt init` before you change a shared file, before you create or remove a worktree, and when a wt command or hook reports [CONFLICT], [UNREGISTERED], [CHANGED] or an exit code other than 0.
---

# wt: shared context across worktrees

`wt` keeps shared, untracked agent context in sync between the main worktree and
every linked worktree. `wt tracked` lists the shared paths of this repository. If it
answers that wt is not initialized, this skill does not apply: do not run `wt init`
unless the user asks for it.

## Worktrees

- Create worktrees with `git worktree add`: the Git `post-checkout` hook normally
  registers them. If `git worktree add` prints a `wt: post-checkout:` line, run
  `wt status`. A worktree created by Claude Code (`--worktree`,
  `isolation: "worktree"`) is registered by the first `wt sync --all`; if it already
  holds shared files of its own (missing from, or different from, the main
  worktree), run `wt attach <path>`.
- When the hooks of Claude Code are installed (`wt doctor` checks them), they run
  `wt sync --all` when a session starts and at the end of every turn, and they
  guard `git worktree remove` run through the Bash tool: the removal is blocked
  when the synchronization does not exit with 0 or when a worktree lives inside
  another one. Without the hooks, run `wt sync --all` at task start and before
  completing a task. In a plain terminal, remove a worktree with `wt remove`.
  Never remove a worktree with `rm -rf` or `git worktree prune`.

## Shared files

- Before modifying shared context, run `wt sync --all` and re-read the file. After
  modifying it, run `wt sync --all` again.
- Check the exit status: 0 success, 10 conflict or worktree to attach, 11 retry
  later (lock timeout or concurrent changes), 20 error. Never treat a partial sync
  as successful.
- Never commit the shared resources to the main Git repository.
- Never delete or edit the state of wt (archives, pairs, registry, conflict
  entries) by hand; only the working copies of `--manual` are yours to read and
  edit. Leave `config.yml` to the user: run `wt track`, `wt untrack` or
  `wt config edit` only when the user asks for it.
- Run `wt prune` only when the user asks for it: it deletes the versions of the
  closed conflicts and other copies that may be the only ones left.
- A synchronization updates files on disk, not context already loaded into an AI
  session. Re-read shared instructions and memory when needed.

## Conflicts

- On exit 10, follow the `action:` line under each entry. `wt conflicts` lists the
  conflicts of the current worktree, `wt conflicts --all` those of every worktree.
  In a linked worktree, resolve only the conflicts of that worktree and ask the
  user about the others; in the main worktree, add `--worktree <path>`.
- To resolve a conflict, run `wt resolve <file> --manual` first: it writes working
  copies of the versions it has (hub, worktree, base, candidate) and prints their
  paths. Write the merged result to a new file and run
  `wt resolve <file> --apply <merged-file>`. `--apply`, `--root` and `--local`
  write nothing until `--manual` has shown the current versions. A `[RESOLVED]`
  line means the conflict is closed, whatever the exit code (another conflict may
  still be open); if wt wrote nothing because a replica changed, run `wt sync`,
  then `--manual` again.
- Preserve valid changes from every agent. Ask the user when instructions
  conflict semantically or the intended resolution is unclear.
- Use `--root` or `--local` only when the user asks for it, or when the discarded
  version contains nothing to preserve. Do not use force or prefer-newer to bypass
  conflicts.
- When the Stop hook stops a turn for a conflict, resolve it or ask the user; it
  stops each session only once per conflict.

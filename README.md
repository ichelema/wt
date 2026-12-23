# wt

`wt` extends `git worktree`: it keeps untracked agent context files, such as `CLAUDE.md`,
`handoff.md` and `memory/`, in sync in both directions between the main worktree (the hub) and
every linked worktree, using Unison. Each worktree holds real copies, not links. When a text file
changed on both sides, wt runs a three-way merge; a conflict keeps both versions and is never
overwritten.

## Requirements and tested versions

- Ruby >= 4.0
- Git
- Unison

Tested with Ruby 4.0.7 (RubyGems 4.0.20), Git 2.56.1, Unison 2.54.0 and Claude Code
2.1.346–2.1.356, on Arch Linux. Earlier versions are not tested. Linux is the only tested
platform; macOS is expected to work but is not tested. There is no CI.

## Installation

The gem is not published on RubyGems.org: install it only from a copy of this project. Build and
install it from the project folder:

```sh
gem build wt-sync.gemspec
gem install --local wt-sync-<version>.gem
```

`gem build` writes `wt-sync-<version>.gem` in the current folder (the version in
`lib/wt/version.rb`). Install
it once for each Ruby version in which you need `wt`. No version manager is required. The hooks
call `wt` by name from the `PATH`, so `wt` must be in the `PATH` of Git and of Claude Code.
Another program named `wt` in the `PATH` (for example worktrunk) conflicts with it; `wt doctor`
warns when the first `wt` in the `PATH` is not this version.

After an upgrade, run `wt init` again in each repository: it rewrites the `post-checkout` adapter
in `.git/unison/` when its text changed. `wt init` never changes an existing `config.yml`.

## Quick start

In a Git repository. A shared path that Git tracks makes `wt init` exit with 20 and write
nothing: untrack it first (`git rm --cached CLAUDE.md`), or write `.git/unison/config.yml` with
your own list of paths first.

```sh
wt init
```

```text
Initialized wt in <path>/.git/unison
Shared paths: CLAUDE.md, handoff.md, memory
Installed the post-checkout hook: <path>/.git/hooks/post-checkout
```

`wt init` creates `.git/unison/` in the Git common directory: `config.yml` with the default paths,
the `pairs/`, `conflicts/` and `state/` directories, the `post-checkout` adapter and `sync.lock`.
It writes the block of `.git/info/exclude` and installs the Git `post-checkout` hook. A second
`wt init` keeps the configuration and changes nothing when the files are current.

```sh
git worktree add .claude/worktrees/feature -b feature
```

```text
[REGISTERED] .claude/worktrees/feature: new pair <id>
[OK] .claude/worktrees/feature: synchronization complete
```

`git worktree add` runs the `post-checkout` hook of wt, which registers the new worktree and
synchronizes it with the main worktree. Worktrees below the main worktree are printed by their
path relative to it; others by their absolute path.

```sh
echo "shared note" >> .claude/worktrees/feature/CLAUDE.md
wt sync --all
```

```text
[OK] .claude/worktrees/feature: synchronization complete
All replicas hold the same files after 1 pass
```

```sh
wt status
```

```text
[LAST] .claude/worktrees/feature: <time> ok
[OK] .claude/worktrees/feature: nothing to synchronize
```

```sh
wt list
```

```text
[HUB] <path>: master
[REGISTERED] .claude/worktrees/feature: feature; last result <time> ok
```

```sh
wt doctor
```

```text
ok       ruby: <version>
ok       git: <version>
ok       unison: <version>
ok       repository: main worktree <path>, Git directory <path>/.git
ok       state: <path>/.git/unison
ok       config: shared paths: CLAUDE.md, handoff.md, memory
ok       exclude: <path>/.git/info/exclude
ok       hook: <path>/.git/hooks/post-checkout
warning  claude hooks: missing SessionStart, PreToolUse, Stop: run 'wt hooks install'
ok       wt: <path>/wt, version <version>
```

```sh
wt hooks install          # ~/.claude/settings.json, or $CLAUDE_CONFIG_DIR/settings.json
# or, for this repository only:
wt hooks install --local  # .claude/settings.local.json of the main worktree
```

With `--local` the command also adds `/.claude/settings.local.json` to `.git/info/exclude` when
Git neither tracks nor ignores that file (the last line of the output below). When Git already
ignores it, for example through the global ignore file that Claude Code writes, the last line is
missing; when Git tracks it, the last line says `Git tracks <path>: git status shows its changes`.

```text
Wrote <path>/.claude/settings.local.json
  SessionStart: added
  PreToolUse: added
  Stop: added
Added /.claude/settings.local.json to <path>/.git/info/exclude: git status does not show it
```

## Configuration

`.git/unison/config.yml`, in the Git common directory, holds the configuration of the repository:

```yaml
version: 1
paths:
  - CLAUDE.md
  - handoff.md
  - memory
max_passes: 5
lock_timeout_seconds: 30
auto_merge_text: true
```

These are the defaults `wt init` writes. `version` must be `1`; `paths` a non-empty list of paths;
`max_passes` an integer greater than or equal to 1; `lock_timeout_seconds` a number greater than
or equal to 0; `auto_merge_text` `true` or `false`. An unknown key, a repeated key, the merge key
`<<` or a second YAML document stops wt with exit code 20.

`wt track <path>` and `wt untrack <path>` change `paths` and the block of `.git/info/exclude`, and keep
the comments of the file; a list written on one line, `paths: [a, b]`, needs `wt config edit`. Then
`wt sync --all` brings a new path to every worktree.

- `wt track` checks the path in the main worktree and in every linked one, with the rules below, and
  writes nothing when it refuses it (exit code 20). A path that Git tracks must leave Git first:
  `git rm -r --cached -- <path>`, then a commit. A path inside a shared one is shared already; a path
  that contains shared ones takes their place.
- `wt untrack` deletes no file, and names the copies that are not the same in two worktrees. Git shows
  the path again, and `git worktree remove` refuses a worktree that holds it; when another rule of Git
  still ignores the path, it deletes that copy without a warning, and `wt untrack` says so. A path with
  an open conflict stays until you resolve it, unless wt can no longer synchronize it. The last path of
  the list stays too.

`wt config show` prints the values in use, also the ones that the file does not hold; `wt tracked`
lists the shared paths alone. `wt config validate` checks the file, and the rules below in the main
worktree and in every linked one: it lists every path that is not valid and exits with 20.

`wt config edit` opens a draft in the editor of Git (`GIT_EDITOR`, `core.editor`, `VISUAL`, `EDITOR`,
then `vi`), and takes the lock only after the editor closes. A text that `wt config validate` would
accept becomes the configuration, and the block of `.git/info/exclude` follows it. Otherwise the
configuration does not change, wt exits with 20, and the next `wt config edit` opens the draft again:
save it to use it, also without a change (`:w` in vi), or save an empty text to give up. When
`config.yml` changed while the editor was open, wt does not overwrite it, and says where your text is.
A path leaves the list with the rules of `wt untrack`.

After a change by hand run `wt init`, so that the block of `.git/info/exclude` follows the new list.
`wt doctor` fails when `wt init` would change that file.

A path that leaves the list and comes back deletes nothing: a file that one replica lost meanwhile
comes back at the first synchronization, and the changes go on with the common version of before. After
a change by hand this holds only when `wt init` or a synchronization saw the list without the path.
A directory that became a file meanwhile, or the other way round, is an error of that path alone:
make the replicas the same by hand.

Allowlist rules, checked in every replica of a synchronization:

- Paths are relative to the root of the repository. An absolute path, the whole repository (`.`),
  a `..` segment and any `.git` segment are rejected.
- A path that Git tracks in any replica is rejected, including a path inside a tracked file or a
  submodule.
- A symbolic link or a special file (FIFO, socket, device) as a path, or as a directory above it,
  is rejected.
- A path that contains the directory of a worktree of the repository, or lies inside it, is
  rejected: with worktrees in `.claude/worktrees/`, `.claude` is rejected; list `.claude/skills`
  and `.claude/rules` instead.
- Overlapping paths collapse to the outer one: `memory/sub`, `memory/` and `./memory` become
  `memory`.
- A Git repository inside a shared path stops `wt sync` with 20 before any write.

The lines that `wt` writes to `.git/info/exclude` stay in a block between
`# BEGIN wt-sync: lines rewritten by wt init` and `# END wt-sync`. `wt init` rewrites the block
to match `paths`; lines outside the block are never changed. A file whose markers are not one
BEGIN line followed by one END line stops `wt init` with 20 before any write.

## Commands

Every command accepts `-h` and `--help`.

| Command | Options | What it does |
|---|---|---|
| `wt init` | none | Create `.git/unison/` with `config.yml` and the state, the block of `info/exclude` and the Git `post-checkout` hook. |
| `wt doctor` | `--json` | Check Ruby, Git, Unison, the repository, the state, the configuration, the exclusions, the Git hook, the Claude Code hooks and the `wt` in the `PATH`. |
| `wt config` | `show`, `edit`, `validate` | Show, change or check the configuration of this repository. |
| `wt tracked` | none | List the shared paths. |
| `wt track` | `<path>` | Add a path to the shared paths. |
| `wt untrack` | `<path>` | Take a path out of the shared paths, and keep its files. |
| `wt sync` | `--all`, `--dry-run`, `--json`, `--quiet` | Synchronize the shared files with the main worktree; in the main worktree it is `wt sync --all`. |
| `wt status` | `--worktree <path>`, `--json`, `--quiet` | Show the last results, the pending changes and the worktrees to attach. |
| `wt attach` | `[<path>]` | Register a linked worktree (the current one without `<path>`) and synchronize it with the main worktree. |
| `wt remove` | `<path>`, `--json`, `--quiet` | Synchronize a linked worktree, check it against the main worktree, then remove it with `git worktree remove` and delete its pair. |
| `wt list` | none | List the worktrees, whether they are registered and their last results. |
| `wt log` | `[<file>]` | Show the history of the synchronizations, or the saved versions of a shared file. |
| `wt compact` | `--clear` | Reduce the space of the saved versions, or delete them all. |
| `wt conflicts` | `--all`, `--worktree <path>`, `--json` | List the open conflicts with their id, worktree and file. |
| `wt diff` | `<file>`, `--worktree <path>` | Show what the main worktree and a linked worktree changed in a conflict. |
| `wt resolve` | `<file>`, `--worktree <path>`, `--manual`, `--apply <merged-file>`, `--root`, `--local`, `--json` | Show a conflict, prepare its versions or write one version in both replicas. |
| `wt hooks install` | `--local` | Write the Claude Code hooks that run wt. |
| `wt help` | `[command]` | Show help for wt or for a command. |
| `wt version` | `[--json]` | Show the version of wt. |

- `wt attach`, `wt config`, `wt tracked`, `wt track`, `wt untrack`, `wt list`, `wt log`, `wt compact` and
  `wt diff` have no `--json` or `--quiet`.
- `wt list`, `wt log` and `wt conflicts` exit with 0 also when conflicts are open.
- `wt log` shows the last 1000 entries of every worktree, also of the removed ones, from the oldest.
  A synchronization leaves an entry only when it brought news: a change in a replica, a new pair, or
  a result (conflicts and errors included) that is not the last one of the pair. Below the entry there
  is one line for each file that changed (`created`, `updated`, `deleted` or `merged`) and for each
  conflict that closed (`resolved`). A new directory is one change, with all its files. When wt cannot
  write the history, the synchronization keeps its exit code and prints a `[WARNING]` line. A
  synchronization interrupted by a signal may have copied or merged files without an entry, and the
  entry of one that Unison did not finish may not name every file.
- `wt log <file>` shows the saved versions of a shared file (see [Saved versions](#saved-versions)).
- `wt merge-helper` and `wt hook <event>` are internal commands: they are not public and `wt help`
  does not list them.
- `wt sync --all` synchronizes every pair, pass after pass, until they converge; `wt sync
  --dry-run` does one pass even with `--all` and registers no new worktree.
- `wt attach` registers a worktree without a pair and synchronizes it: the first synchronization
  is a union. A file on one side only is copied, a file that differs stays as it is and is a
  conflict, and nothing is deleted. A worktree whose shared files already match the main worktree
  is registered by `wt sync --all` too.

## Saved versions

The shared files are not in the Git repository of the project, so wt keeps their versions in a
private one, `.git/unison/history.git`. Every synchronization saves the shared files of the main
worktree when they changed: first the changes made there, then the ones that each linked worktree
brings. It works without linked worktrees too. `wt sync --dry-run` and `wt status` save nothing.

```sh
wt log handoff.md
```

```text
[SAVED] <time> main worktree
new file mode 100644
--- /dev/null
+++ b/handoff.md
@@ -0,0 +1 @@
+Next step: the tests
[SAVED] <time> .claude/worktrees/feature
--- a/handoff.md
+++ b/handoff.md
@@ -1 +1 @@
-Next step: the tests
+Next step: the release
```

- The versions go from the oldest to the newest, also after their worktree is gone. `<file>` is the
  path that `wt sync` prints, relative to the root of the worktree; a directory shows the versions of
  its files. A file without versions prints `No saved versions of <file>` and exits with 0.
- The bytes are saved as they are, whatever the Git configuration and the `.gitattributes` say. A
  change in a file that is not text gets a line that says so.
- `wt compact` packs the versions without losing any, and prints the space before and after. wt never
  does it by itself: 1000 versions of the files of this project take 19 MB, and 0.8 MB after it.
- `wt compact --clear` deletes every version, for example to forget a password, or to start again
  when `history.git` is damaged. The entries of `wt log` stay, and so do the copies in the backups of
  Unison (`.git/unison/pairs/`), in the conflicts (`.git/unison/conflicts/`) and in
  `.git/unison/state/`.
- A save that fails prints a `[WARNING]` line and changes neither the synchronization nor its exit
  code. The hooks of Claude Code do not show warnings.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Success; for `wt sync --all`, convergence verified. |
| 10 | A conflict to resolve, or a worktree to attach. |
| 11 | Lock timeout (`wt compact` too), a file that changed again while wt synchronized it, or no convergence within `max_passes`. Run the command again. |
| 20 | I/O, transfer, dependency or state error; invalid configuration or allowlist; a shared path tracked by Git; an interrupted `wt resolve`. |
| 64 | Invalid command line. |
| 130 | Interrupted by Ctrl-C (`wt: interrupted`). |

Errors are printed on stderr with the prefix `wt: `. A usage error also prints the usage and
points to `wt help`. Exit code 1 or a Ruby backtrace on stderr is always a bug.

## Conflicts

When a file changed on both sides, wt runs a three-way merge with `git merge-file` for every text
file: a file whose three versions (hub, base, worktree) are valid UTF-8 without NUL bytes. A clean
merge reaches both replicas. Changes on the same lines, a missing base, a file that is not text,
and a merge of a `.json`, `.yml` or `.yaml` file whose result is not valid (JSON with repeated
keys included) are conflicts, exit code 10. The syntax check runs only when the base and both
sides are valid: a file that is already invalid in one of the three versions is merged like any
text file. `auto_merge_text: false` turns the merge off. A file
name longer than 234 bytes gets no merge: a change on both sides is a conflict. The base and the
merge candidate stay in the conflict entry.

When someone writes a file while wt merges or copies it, wt synchronizes the pair once more and reads
the new version. If the file changes again, `wt sync` prints a `[CHANGED]` line and exits with 11: the
version just written is still in its worktree, and the next `wt sync` merges it or opens a conflict. A
file that is deleted at that moment is an error, exit code 20, without a second try. wt cannot lock an
editor out: a program that opens a file just before Unison replaces it writes to the old copy, and
that write is lost.

Binary files, links and special files:

- A binary or non-UTF-8 file inside a shared path is synchronized byte for byte when one side
  changes. A change on both sides is a conflict (`not a text file`, exit code 10): wt does not
  write a candidate and keeps both originals.
- A symbolic link inside a shared path is synchronized as a link. When both sides change it
  (different targets, or a link against a file) it is a conflict, in the simulation too, and it is
  never merged as text. A symbolic link as a shared path, or as a directory above it, is rejected
  by the allowlist with 20 in every replica.
- A special file (FIFO, socket, device) as a shared path, or as a directory above it, is rejected
  by the allowlist with 20. Inside a shared directory Unison does not synchronize it: wt exits
  with 20 (`has unknown file type`) and records no conflict entry; move the file out by hand.

Every conflict has an id, printed by `wt sync` below each `[CONFLICT]` line and listed by `wt
conflicts`, and an entry in `.git/unison/conflicts/<id>/` with the versions of both sides, the
base and the candidate when available. A conflict closes by itself when a later synchronization no
longer finds it; the entry and its copies stay.

The resolution flow:

1. `wt sync` exits with 10 and prints `[CONFLICT]` with `id:` and an `action:` line.
2. `wt conflicts` lists the open conflicts of the worktree; `wt conflicts --all` those of every
   worktree; `wt conflicts --worktree <path>` those of one pair.
   `wt diff <file>` shows what each side changed since the base, in the unified format, from the
   versions that the last `wt sync` recorded; without a base it compares the two sides. It only
   reads: prepare the merged file from the copies of the next step, not from this output.
3. `wt resolve <file> --manual` writes working copies of the versions it has (`hub`, `worktree`,
   `base`, `candidate`, with the extension of the file) in
   `.git/unison/conflicts/<id>/manual/` and marks them as analyzed. In the main worktree,
   `--worktree <path>` names the pair (without it, exit 64 with the list of pairs); in a linked
   worktree a conflict of another worktree needs `--worktree <path>` too.
4. Write the merged result to a new file and run `wt resolve <file> --apply <merged-file>`.
   `--apply` refuses a conflict marker that neither the hub nor the worktree version had, and
   invalid JSON or YAML when every version present is valid and the merged file is not empty (an
   empty file is written as it is). `--root` and
   `--local` write the version of the main worktree or of the linked worktree in both replicas,
   and delete the file when that side has none. Every replaced version stays in the conflict
   entry.
5. `--apply`, `--root` and `--local` write nothing and exit with 10 until `--manual` has shown the
   current versions, and exit with 10 when a replica changed since `--manual` (run `wt sync`,
   then `--manual` again). A `[RESOLVED]` line means the conflict is closed, whatever the exit code (another
   conflict may still be open). wt then synchronizes every pair and exits with the worst code. A
   resolution that stopped after its first write stops every synchronization with 20 until the
   same command runs again.

## Hooks

Git `post-checkout`. `wt init` installs it in `.git/hooks/post-checkout` in the Git common
directory, unless `core.hooksPath` is set or a foreign hook is already there: in those cases wt
writes no hook and prints the line to add by hand. The hook runs the adapter
`.git/unison/post-checkout`, which calls `wt attach` for a new linked worktree and does nothing
for other checkouts. It always exits with 0, so `git worktree add` succeeds even when `wt attach`
fails; the diagnostic says to run `wt status` in the new worktree. A repository without `wt init`
is left alone, and `git worktree add --no-checkout` and `--orphan` run no hook.

Claude Code. `wt hooks install` writes three hooks into `~/.claude/settings.json`, or
`$CLAUDE_CONFIG_DIR/settings.json` when that variable is set; `wt hooks install --local` writes
them into `.claude/settings.local.json` of the main worktree and adds `/.claude/settings.local.json`
to `.git/info/exclude` when Git neither tracks nor ignores that file. The command keeps every other
setting and hook, leaves the settings file as it is when the hooks are already there (with `--local`
it still adds the missing line to `.git/info/exclude`), refuses a file that is not valid JSON, and writes through a symbolic link
keeping the mode and group of the file. There is no command that removes the hooks: edit the file
by hand. `wt doctor` warns when the hooks are missing and when `wt` is missing from the `PATH` or
the first `wt` in the `PATH` is not this version of wt.

- `SessionStart` runs `wt sync --all` when a session starts. When it exits with a code other than
  0, it prints the report and the next step on stdout for the model; it never blocks the session.
- `PreToolUse` on `Bash` runs `wt sync --all` before a command that contains `git … worktree
  remove` (also with `-C`, `-c`, `--git-dir`, in a chain or inside `bash -c`). It blocks the
  command (exit code 2) with the report when the synchronization does not exit with 0, when the
  hook itself fails, or when a linked worktree contains another worktree or the main worktree. Any
  other command passes at once.
- `Stop` runs `wt sync --all` at the end of a turn. A new conflict, or a worktree to attach, stops
  the end of the turn once for each session and each entry, with the report for the model. An
  entry still open after that becomes one line for the user only. A session in a linked worktree
  sees the entries of its pair; a session in the main worktree sees the entries of every pair.
  Without a `session_id` the hook never stops the turn.

## Shared Context and Worktree Protocol

Add this section to the `CLAUDE.md` of a repository that uses wt:

```markdown
## Shared Context and Worktree Protocol

This repository uses `wt` to keep shared, untracked agent context in sync between
the main worktree and every linked worktree.

Shared resources: `CLAUDE.md`, `handoff.md` and `memory/` (the authoritative list
is `paths` in `config.yml`, in the `unison` directory of the Git common directory).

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
- Before modifying shared context, run `wt sync --all` and re-read the file. After
  modifying it, run `wt sync --all` again.
- Check the exit status: 0 success, 10 conflict or worktree to attach, 11 retry
  later (lock timeout or concurrent changes), 20 error. Never treat a partial sync
  as successful.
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
- Never delete or edit the state of wt (archives, pairs, registry, conflict
  entries) by hand; only the working copies of `--manual` are yours to read and
  edit. Leave `config.yml` to the user: run `wt track`, `wt untrack` or
  `wt config edit` only when the user asks for it.
- Never commit the shared resources to the main Git repository.
- A synchronization updates files on disk, not context already loaded into an AI
  session. Re-read shared instructions and memory when needed.
```

## Known limits

- The `PreToolUse` hook has no `onFailure: block`: if `wt` fails (for example, it is not in the
  `PATH`), `git worktree remove` runs without a synchronization.
- The `Stop` reminder for a conflict already notified goes to the user only, not to the model.
- A Git alias or a script that runs `git worktree remove`, and a variable subcommand such as `git
  worktree $op`, is not recognized. A removal in another repository (`git -C /other worktree
  remove …`, `cd /other && git …`) is not protected: the hook synchronizes the repository of the
  session.
- In a chain such as `echo x >> memory/a.md && git worktree remove wt` the hook synchronizes
  before the whole chain, so the change of `echo` is lost.
- A synchronization longer than the hook timeout (600 s) lets the command run.
- A removal in a terminal outside Claude Code goes through no hook: use `wt remove`.
- A removal done by Claude Code itself (`ExitWorktree` with `remove`, worktrees of subagents with
  `isolation: "worktree"`) goes through no hook and is not tested.
- With `--local`, a session started inside a linked worktree does not read the hooks.
- A worktree created by Claude Code gets no `post-checkout` hook and has no shared files until the
  first `wt sync --all`.
- A direct `git worktree remove` racing with a `wt sync --all` of another session: wt keeps copies
  of the files that disappeared in `.git/unison/state/kept/<pair-id>/`, and the file stays missing
  until it is copied back.
- `wt attach` on a pair in recovery is a union without base: a file deleted after the last
  synchronization comes back, and a one-sided change becomes a conflict.
- An interrupted `wt resolve` stops every synchronization with 20 until the same command runs
  again.
- `wt status` and `wt sync --dry-run` simulate one pair at a time without merge: a real conflict
  can show as `[PENDING] merge` with exit 0, and a conflict between two linked worktrees shows
  only in `wt sync --all`.
- The shared files are not in the Git repository of the project: their saved versions stay in
  `.git/unison/history.git`, and nothing carries them to another clone.
- Saved versions: of the permissions only the executable bit is kept, and an empty directory is not
  saved. A change made in the main worktree while wt synchronizes may have a linked worktree as its
  origin, and one that a linked worktree brought in a synchronization interrupted by a signal the
  main worktree. A large file that changes often makes `history.git` grow. A symbolic link named
  `.gitmodules` inside a shared path stops every save, with a warning: Git refuses it.
- A `[MISSING]` conflict entry, the `--manual` copies, kept copies and moved leftovers stay until
  a future `wt prune` (P1).
- A file name longer than 234 bytes gets no merge.

wt offers no realtime synchronization and no transactional guarantee against writes made outside
wt.

## Tests

The tests use Minitest. For development (mise is only the development tool; `wt` does not need
it):

```sh
mise exec -- bin/ptest --coverage   # the whole suite, with line and branch coverage
mise exec -- bundle exec rubocop    # the linter
```

The acceptance tests T01–T38 run with real Git and Unison in temporary directories. They never
touch a project of the user or `~/.unison`. They are the tests in `test/integration/`; the map
from each acceptance test to the tests that prove it is in
[test/integration/ACCEPTANCE.md](test/integration/ACCEPTANCE.md).

Test results. Last run: 2026-12-23, wt 0.2.1, Linux: 1166 tests, 0 failures, line coverage
99.23 %, branch coverage 94.79 %.

## Not in v1

`wt add`, `wt move`, `wt prune`, `wt repair` and `wt watch` (P1/P2); publication on RubyGems.org.

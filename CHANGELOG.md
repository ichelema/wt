# Changelog

All notable changes to wt are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- `wt sync` is faster with many shared files: it reads each one 3 times in every worktree, and no longer 4 or more.
  With 5,000 files and no change `wt sync --all` takes 1.2 seconds instead of 1.5 with the gem, and 0.9 instead of
  1.2 with the binary. With a few dozen files the time is the same (ICH-894).

### Fixed

- `wt log` names only the files that Unison transferred. A file that an agent changed and put back while `wt sync` was
  running could be there too (ICH-894).

## [0.3.3] - 2026-12-31

### Added

- `curl -fsSL https://ichelema.github.io/wt/install.sh | sh` installs and updates the binary. The script starts
  the new `wt` once before it replaces the installed one, which stays when a step fails.

### Changed

- The binary synchronizes many shared files in less than half the time: from 3.3 to 1.2 seconds with 5,000 files
  and no change. It was slower than the gem from a few hundred files on, and now it is faster.

## [0.3.2] - 2026-12-31

### Added

- Each release on GitHub has `wt` compiled for Linux x86-64: `wt-linux-x86_64.tar.gz`, with its SHA-256
  checksum. This `wt` does not need Ruby; it needs Git, Unison and glibc 2.38 or later (ICH-845). The README
  says how to install it (ICH-846).
- `wt prune` deletes the copies of shared files that no other command deletes: the closed conflicts, the files
  of removed worktrees and the leftovers of interrupted merges. An open conflict stays. `--dry-run` shows the
  list first, and `--json` prints it as JSON (ICH-883).

### Changed

- `config.yml` has one form: each `key: value` on a line of its own. These files are now an error with exit
  code 20: braces around the keys, such as `{version: 1, paths: [memory]}` or JSON; `? key`; a tag or an
  anchor on a key; a list in brackets whose lines below are not indented with spaces (ICH-842).
- When `wt` is not in the `PATH`, `wt doctor` and the `post-checkout` hook give the address of the installation
  instructions, for the gem and for the binary, and no longer `gem install wt-sync`. Run `wt init` again in
  each repository to update the hook (ICH-846).

### Fixed

- A value of `config.yml` that YAML cannot build, such as `max_passes: !!float x`, is an error with exit code
  20 and no longer a Ruby backtrace (ICH-842).
- `wt config edit` keeps the text that you save after a Ctrl-C that stopped a command of the editor, such as
  `:!make` in vim, also where `sh` is dash, as on Debian and Ubuntu: the text was lost, with exit code 20. When
  Ctrl-C ends the editor, the message is now `exited with 130` and no longer `was stopped` (ICH-845).
- `wt sync` no longer stops with a Ruby backtrace in a repository whose path is not ASCII, when Unison left
  behind an unfinished directory that holds a name that is not ASCII (ICH-883).

## [0.3.1] - 2026-12-24

### Changed

- When `wt` is not in the `PATH`, `wt doctor` and the `post-checkout` hook say to run
  `gem install wt-sync`, not to install the gem from the source folder. Run `wt init` again in each
  repository to update the hook.

## [0.3.0] - 2026-12-24

### Added

- wt is published on RubyGems.org: `gem install wt-sync` installs it. The gem is signed.
- wt has a license: MIT.
- The `wt` skill, in `skills/wt/SKILL.md`, tells an agent when to synchronize and how to resolve a conflict.
  It replaces the section of the README to copy into `CLAUDE.md`.

## [0.2.2] - 2026-12-23

### Fixed

- A file that someone writes while `wt sync` merges or copies it no longer ends in exit code 20 with an
  internal error of Unison. wt synchronizes the pair once more and reads the new version; if the file
  changes again, it prints a `[CHANGED]` line and exits with 11. A merge of a version that was replaced
  meanwhile is discarded, instead of reaching the main worktree alone. `wt status`, `wt list`, `wt log`
  and the JSON show the new outcome `changed`. Unison keeps three versions of a file in the backup of the
  pair, instead of two, so that the next `wt sync` still has the base of the merge (ICH-808).
- The temporary files that Unison leaves when a transfer does not finish (`.unison.*.unison.tmp`) leave the
  worktrees at the next synchronization, as the leftovers of an interrupted merge do. Next to a shared
  file in the root of a worktree they appeared in `git status` (ICH-808).

## [0.2.1] - 2026-12-23

### Added

- `wt diff <file> [--worktree <path>]` shows what the main worktree and a linked worktree changed in
  an open conflict: two differences in the unified format, from the common base to each side, or
  one between the two sides when wt has no base. A deleted side, a file that is not text, a
  symbolic link, a directory and different permissions get a line that says so. It compares the
  versions that the last `wt sync` recorded, says when a file changed after that, takes no lock and
  writes nothing; the Git configuration of the user does not change its output (ICH-800).
- `wt log` shows the history of the synchronizations of every worktree, also of the removed ones: the
  time, the result, the number of changes, the files that changed or that wt merged, the conflicts that
  closed, the open ones with their id and the errors. `wt sync`, `wt attach`, `wt remove`, `wt resolve` and the hooks add an entry to
  `.git/unison/state/history.jsonl` when they bring news; the last 1000 stay. A history that wt cannot
  write is a `[WARNING]` line, and `warnings` in the JSON of `wt sync` and `wt remove`, and never
  changes the exit code (ICH-801, ICH-809).
- Every synchronization saves the shared files of the main worktree, when they changed, in a private
  Git repository, `.git/unison/history.git`: first the changes made there, then the ones that each
  linked worktree brings. `wt log <file>` shows the versions of a file, or of the files of a
  directory, with the time, the worktree that brought the change and the difference from the version
  before. The repository of the project and the Git configuration of the user do not change, and do
  not count. A save that fails is a `[WARNING]` line and never changes the exit code (ICH-809).
- `wt compact` packs the saved versions and prints the space before and after; `wt compact --clear`
  deletes them all (ICH-809).
- `wt config show` prints the configuration with the values in use, also the defaults that the file does
  not hold; `wt config validate` lists every shared path that a synchronization would refuse in any
  worktree; `wt tracked` lists the shared paths. `wt config edit` opens the configuration in the editor
  of Git: a text that is not valid does not replace it and stays in a draft, which the next edit opens
  again and uses when you save it; a valid one also updates the block of `.git/info/exclude`. An error
  on `paths` in `config.yml` now names every item that is not valid (ICH-802).
- `wt track <path>` adds a path to the shared paths, after the checks of a synchronization in every
  worktree, and `wt untrack <path>` takes one out and keeps its files. Both also update the block of
  `.git/info/exclude`, so `wt init` is not needed, and keep the comments of `config.yml` (ICH-803).

### Fixed

- A path taken out of `paths` and put back no longer deletes files: a file that one replica lost while the
  path was not shared comes back at the first synchronization, and the changes go on with the common
  version of before. Until now `wt sync` deleted it in every replica, with exit code 0 (ICH-803).

## [0.2.0] - 2026-12-21

### Added

- `README.md`: installation from the project folder, configuration, the commands with their exit
  codes, conflicts, the hooks, the section to add to `CLAUDE.md`, the tested versions and the known
  limits. `test/integration/ACCEPTANCE.md` maps each acceptance test T01–T38 to the tests that prove
  it (ICH-782).
- Hooks of Claude Code, run by the internal command `wt hook <event>`. `wt hook session-start`
  runs `wt sync --all` when a session starts and, when it does not exit with 0, gives the report
  and the next step to the model; it never blocks the session. `wt hook pre-tool-use` reads the
  Bash command and, when it runs `git … worktree remove` (also with `-C`, `-c`, `--git-dir`, in a
  chain or inside `bash -c`), runs `wt sync --all` first and blocks the command (exit code 2) with
  the report when the synchronization does not exit with 0, or when the hook itself fails. Any
  other command passes at once, without loading the rest of wt. Outside a repository where
  `wt init` ran the hooks do nothing (ICH-778).
- `wt hook stop`, the `Stop` hook of Claude Code, runs `wt sync --all` at the end of a turn. For a
  new conflict, or a worktree with its own shared files to attach, it stops the end of the turn
  once for each session (exit code 2) and gives the model the conflict, the worktree and the
  `wt resolve` or `wt attach` command; it records what it told each session in
  `.git/unison/state/notified.json`. An entry still open after that, and a synchronization that
  exits with 20, become one line for the user (`systemMessage`), never for the model. A session in
  a linked worktree sees the entries of its worktree only, a session in the main worktree the
  entries of every worktree (ICH-779).
- `wt hooks install [--local]` writes the three hooks of Claude Code (`SessionStart`,
  `PreToolUse` on `Bash`, `Stop`) into `~/.claude/settings.json`, or
  `$CLAUDE_CONFIG_DIR/settings.json`, or with `--local` into `.claude/settings.local.json` of the
  main worktree, which it adds to `.git/info/exclude` when Git neither tracks nor ignores it. It
  keeps every other setting and hook,
  writes nothing when the hooks are there, refuses a file that is not valid JSON, and writes
  through a symbolic link with the permissions and the group of the file. `wt doctor` warns when the hooks are
  missing and when the `wt` in the `PATH` is not this version of wt (ICH-781).
- `wt resolve <file>` closes an open conflict. Without an action it shows the conflict and writes
  nothing; `--manual` writes working copies of the hub, worktree, base and candidate versions in
  `.git/unison/conflicts/<id>/manual/`; `--apply <merged-file>`, `--root` and `--local` write one
  version in both replicas, only while they are still the versions that `--manual` showed (exit
  code 10 otherwise), and keep every replaced version in the conflict entry. `--apply` refuses a
  conflict marker that neither the hub nor the worktree version had, and invalid JSON or YAML when every version present is valid and the file is
  not empty. The command then synchronizes every pair and exits
  with the worst code. A resolution interrupted after its first write stops every synchronization
  until the same command completes it. `--worktree` names the pair, `--json` prints a document
  (ICH-742).
- Under every conflict with an id, `wt sync`, `wt attach`, `wt status` and `wt remove` print
  `action: wt resolve <file> --worktree <path> --manual`, and the JSON output has the same command
  in `action` (ICH-742).
- Three-way merge of the shared text files: when a file changed on both sides, `wt sync`,
  `wt sync --all`, `wt attach` and `wt remove` merge the two versions with their common base
  (`git merge-file`). A clean merge reaches both replicas; changes on the same lines, a missing
  base, a file that is not text (valid UTF-8 without NUL bytes) and a `.json`, `.yml` or `.yaml`
  file that the merge would leave invalid, when the base and both sides are valid, are conflicts
  (exit code 10), with the base and the
  merge candidate kept in the conflict entry. `auto_merge_text: false` in `config.yml` turns the
  merge off. `wt status` and `wt sync --dry-run` list such a file as a pending `merge`. A file whose
  name is longer than 234 bytes gets no merge: a change on both sides is a conflict (ICH-740).
- Before every run of Unison, `wt sync`, `wt sync --all`, `wt attach` and `wt remove` move the
  leftovers of an interrupted merge (`.unison.merge*` files that a killed Unison left in a replica)
  to `.git/unison/state/merge-leftovers/`, so that they never reach the other worktrees, and print
  a `[LEFTOVER]` line for each. `wt status` and `wt sync --dry-run` list them without moving them,
  and name `wt attach` for those of a worktree that `wt sync` leaves unregistered (ICH-741).
- `wt sync`, `wt sync --all`, `wt attach` and `wt remove` record every conflict in
  `.git/unison/conflicts/<id>/`, with a copy of the hub and worktree versions, and keep the same id
  while the conflict stays open; a replica that changes adds a new snapshot. An entry closes by
  itself when a later synchronization no longer finds the conflict. `wt sync` prints the id below
  every `[CONFLICT]` line. New command `wt conflicts [--all] [--worktree <path>] [--json]` lists
  the open conflicts; it takes no lock and exits with 0 also when conflicts are open (ICH-739).
- `wt list` lists every worktree that Git knows, in the order of Git, with its branch, whether it
  is registered and the last synchronization result of its pair, then the pairs without a usable
  worktree as `[MISSING]`. It reads only Git and the state of wt, never the shared files, takes no
  lock and writes nothing; it exits with 0 also when a pair ended with a conflict or an error
  (ICH-731).
- `wt remove <path>` synchronizes the pair of a linked worktree, checks that the worktree and the
  main worktree hold the same shared files, then runs `git worktree remove` and deletes the pair. A
  conflict or an error of the pair, a worktree with shared files of its own, or another worktree
  inside it stops the removal (ICH-730).
- `wt sync`, `wt sync --all`, `wt attach` and `wt remove` delete the state of the pairs whose
  worktree Git no longer lists, of the generations that a new registration replaced, and the state
  directories that no pair names, with a `[DELETED]` line. `wt status` and `wt sync --dry-run` show
  such a pair as `[MISSING]` with "the next wt sync deletes it" (ICH-729).
- `wt attach [<path>]` registers a linked worktree and synchronizes it with the main worktree; on
  a pair that needs recovery it registers a new generation, and its first synchronization is a
  union of the two sides. `wt init` installs the Git hook `post-checkout`, which runs `wt attach`
  after `git worktree add`; with `core.hooksPath` set, or another hook already there, it prints the
  line to add by hand, and `wt doctor` reports the missing hook (ICH-727, ICH-728).
- `wt status [--worktree <path>] [--json] [--quiet]` shows the last result of every pair, the
  pending changes and the worktrees to attach, and changes nothing (ICH-709).
- `wt sync --all`, and `wt sync` in the main worktree, synchronize every pair, pass after pass,
  until the replicas converge (exit code 11 after `max_passes`), and register by themselves a
  worktree without a pair whose shared files all match the main worktree; a worktree with shared
  files of its own is left alone, with the `wt attach` command and exit code 10. `wt sync
  --dry-run` lists the pending changes and changes neither the replicas nor the base (ICH-707,
  ICH-708).
- `wt sync` synchronizes the shared files of a linked worktree with the main worktree in both
  directions, through Unison, with one Unison state for each generation of the pair in
  `.git/unison/pairs/<pair-id>/` and a `wt-pair-id` marker in the Git directory of the worktree.
  Additions, changes and deletions reach the other side; a file changed on both sides is a
  conflict (exit code 10) that keeps both versions. A pair whose archives changed, whose main
  worktree moved, or whose Unison was killed needs recovery (exit code 20). A Git repository inside
  a shared path, or a hub or worktree path with a line break, stops wt before any write (ICH-706,
  ICH-707, ICH-724).
- `wt doctor [--json]` checks Ruby, Git, Unison, the repository, the state, the configuration and
  the exclusions; it writes nothing and exits with 20 when a check fails (ICH-700).
- `wt init` creates the state of wt in `.git/unison/` of the Git common directory, with
  `config.yml` and the default shared paths `CLAUDE.md`, `handoff.md` and `memory`, writes their
  lines to `.git/info/exclude` and takes an interprocess lock (`sync.lock`); run again from any
  worktree, it keeps the configuration. wt reads `config.yml` strictly: an unknown key, a repeated
  key, the merge key `<<`, a second YAML document, or a path that the allowlist refuses (absolute,
  with `..` or `.git`, tracked by Git, a link or a special file, a path that holds or lies inside a
  worktree) stops wt with exit code 20 (ICH-697, ICH-698, ICH-699).
- `wt`, the command of the gem `wt-sync`, installed from the project folder, with `wt help
  [command]` and `wt version [--json]`. Errors go to stderr with the prefix `wt: `; the exit codes
  are 0 (success), 10 (conflict), 11 (no convergence or lock timeout), 20 (error), 64 (invalid
  usage) and 130 (interrupted with Ctrl-C). Options are never abbreviated, and the `--json` output
  stays valid when a path is not UTF-8 (ICH-695, ICH-696).

### Changed

- `wt init` keeps its lines of `.git/info/exclude` in a block between `# BEGIN wt-sync: lines
  rewritten by wt init` and `# END wt-sync`, and brings the block to the shared paths of
  `config.yml`: the line of a path taken out of `config.yml` leaves the block, and `wt init` prints
  the paths that Git shows again, those that `git check-ignore` no longer reports as ignored. Lines outside the block are never changed. The first
  `wt init` on a file without the block moves into it the lines of the current paths and of the
  default paths (`/CLAUDE.md`, `/handoff.md`, `/memory`), which an earlier wt wrote. Markers that
  are not one BEGIN line followed by one END line stop `wt init` with exit code 20 before any
  write. `wt init` replaces the file with a new one that keeps its mode and group; ACLs and hard
  links are not kept. `wt doctor` fails whenever `wt init` would change the file, also for a line of
  a path that is no longer shared (ICH-703).

### Fixed

- When `wt` is not in the `PATH`, `wt doctor` and the Git `post-checkout` hook no longer tell to run
  `gem install wt-sync`: the gem is not published, so that command would look for it on
  RubyGems.org. They now point to the source folder of wt and its README. Run `wt init` again to
  update the hook (ICH-782).
- A shared symbolic link whose target changed in a different way on each side (or that both sides
  added with different targets) is a conflict: `wt sync` exits with 10 and records the entry, with
  the SHA-256 digest of the target of each side, instead of exiting with 20 without an entry.
  `wt sync --dry-run` and `wt status` show it too (ICH-744).
- When Unison is killed while a merge helper runs, after a clean merge of another file, `wt sync`
  no longer runs Unison again: it exits with 20 ("Unison was killed by a signal") and leaves the
  leftovers of the interrupted merge in place until the helper ends. The next `wt sync`,
  `wt sync --all`, `wt attach` or `wt remove` moves them; `wt status` and `wt sync --dry-run` only
  list them (ICH-754).
- When that helper is still running after `lock_timeout_seconds`, `wt sync --all` runs no other
  pair: it no longer moves the leftovers of the hub or runs Unison on it while the helper may still
  write there. Each pair that did not run reports the same error, and the command exits with 20
  (ICH-754).
- A worktree without a pair whose shared files differ from the hub only by a setuid or setgid bit
  is registered by `wt sync --all`, and `wt status` no longer reports it: wt compares the
  permissions as Unison does, with the mask `0o1777`. A different sticky bit still needs
  `wt attach` (ICH-723).
- A worktree moved after its registration (`git worktree move`, the main worktree moved with the
  worktree inside it, a directory above it replaced by a link), a worktree whose marker names a
  pair that `.git/unison/state/pairs.json` no longer holds, and a worktree whose marker is not the
  one wt wrote are no longer registered again by `wt sync --all`: that registration was a union
  without a base, which brought back the files deleted since the last synchronization. `wt sync`,
  `wt sync --all`, `wt status` and `wt remove` now exit with 20 for such a worktree and name
  `wt attach <path>`, the only way out, which deletes the old pair. Until then the old pair is no
  longer deleted as an orphan (ICH-732).
- A worktree that Git is removing while another session runs `wt sync --all` no longer makes its
  deleted files disappear for good. Before every run of Unison, also in a second pass and in the
  run again without `confirmbigdel`, wt checks that the worktree still has its `.git` and its
  marker; otherwise the pair exits with 20 and Unison does not run. wt records the files that a
  run of Unison deletes in the hub, and when it deletes a pair whose worktree Git removed directly,
  or that a new registration replaced, it keeps the copies of the files that the last run with
  deletions deleted in the hub, and that the hub still lacks, in `.git/unison/state/kept/<pair-id>/`,
  with a `[KEPT]` line and a `kept` field in the JSON (ICH-738).
- `wt remove <path>` exits with 20, without synchronizing or removing anything, when the worktree
  holds a `.git` file that points to a worktree of the repository, also one that Git still lists at
  its old path after `git worktree move`, or to a directory that does not exist: `git worktree
  remove` would delete that worktree with its shared files. A directory that wt cannot read inside
  the worktree also exits with 20, and the list of the worktrees is read again just before
  `git worktree remove` (ICH-790).
- `wt hook pre-tool-use` no longer lets a `git worktree remove` delete a worktree that lives inside
  another one, with its shared files. After `wt sync --all` exits with 0, the hook searches every
  usable linked worktree, with the same search as `wt remove`, and blocks the command (exit code 2)
  when it finds a `.git` file that points to a worktree of the repository (also one that Git lists
  at its old path after `git worktree move`) or to a directory that does not exist, a directory
  that it cannot read, or the main worktree inside a linked worktree. The message names both
  worktrees and the way out for each case, and `wt remove <path>` stays available. As before, the
  hook does not read which worktree the command removes, so such a worktree blocks every
  `git worktree remove` until it moves (ICH-791).
- `wt init` lists the worktrees again after it takes the lock: a worktree created inside a shared
  path while it waited for another wt process now makes it exit with 20, without writing
  `config.yml` or `.git/info/exclude` (ICH-704).

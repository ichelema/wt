# Changelog

All notable changes to wt are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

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

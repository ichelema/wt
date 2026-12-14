# Changelog

All notable changes to wt are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `wt remove <path>` synchronizes the pair of a linked worktree, checks that the worktree and the
  main worktree hold the same shared files, then runs `git worktree remove` and deletes the pair. A
  conflict or an error of the pair, a worktree with shared files of its own, or another worktree
  inside it stops the removal (ICH-730).
- `wt sync`, `wt sync --all`, `wt attach` and `wt remove` delete the state of the pairs whose
  worktree Git no longer lists, of the generations that a new registration replaced, and the state
  directories that no pair names, with a `[DELETED]` line. `wt status` and `wt sync --dry-run` show
  such a pair as `[MISSING]` with "the next wt sync deletes it" (ICH-729).

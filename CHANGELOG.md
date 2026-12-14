# Changelog

All notable changes to wt are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `wt sync`, `wt sync --all` and `wt attach` delete the state of the pairs whose
  worktree Git no longer lists, of the generations that a new registration replaced, and the state
  directories that no pair names, with a `[DELETED]` line. `wt status` and `wt sync --dry-run` show
  such a pair as `[MISSING]` with "the next wt sync deletes it" (ICH-729).

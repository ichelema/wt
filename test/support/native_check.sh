#!/usr/bin/env bash
# Checks a wt on its own, before it is published: native_build.sh and release.yml run it on the binary, on a
# system that has Git and Unison and may have no Ruby. In a repository with an accent in its path it merges
# two changes of a shared file, then checks that `wt hook pre-tool-use` lets `git worktree remove` run,
# and stops it when the worktree has another one inside.
# Usage: test/support/native_check.sh <wt>
set -euo pipefail

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

if [ $# -ne 1 ]; then
  echo "Usage: $0 <wt>" >&2
  exit 2
fi
wt=$(realpath "$1")
work=$(realpath "$(mktemp -d)")
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin" "$work/home" "$work/caffè"
# The post-checkout hook of wt looks for wt in the PATH.
cp "$wt" "$work/bin/wt"
export PATH="$work/bin:$PATH" HOME="$work/home" LC_ALL=C GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=wt GIT_AUTHOR_EMAIL=wt@example.com GIT_COMMITTER_NAME=wt GIT_COMMITTER_EMAIL=wt@example.com

main="$work/caffè/repo"
outer="$main/outer"

# Runs wt in the main worktree. Its output is shown only when it fails.
run_wt() {
  (cd "$main" && wt "$@") > "$work/out" 2>&1 || fail "wt $* exited with $?: $(cat "$work/out")"
}

# Prints the exit status of the hook for `git worktree remove outer`; its message goes to $work/hook.
hook_status() {
  local status=0
  printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git worktree remove outer"}}' "$main" > "$work/input"
  (cd "$main" && wt hook pre-tool-use) < "$work/input" > "$work/hook" 2>&1 || status=$?
  echo "$status"
}

git init -q -b main "$main"
printf '/outer\n/inner\n' > "$main/.gitignore"
git -C "$main" add .gitignore
git -C "$main" commit -q -m start
mkdir "$main/memory"
printf '%s\n' first 2 3 4 5 6 last > "$main/memory/note.md"

run_wt version
echo "$(cat "$work/out"), $(git --version), $(unison -version)"
run_wt init
git -C "$main" worktree add -q --detach "$outer" > "$work/out" 2>&1 || fail "git worktree add: $(cat "$work/out")"
cmp "$main/memory/note.md" "$outer/memory/note.md" || fail "the new worktree has no copy of memory/note.md"

sed -i 's/first/FIRST/' "$main/memory/note.md"
sed -i 's/last/LAST/' "$outer/memory/note.md"
printf '%s\n' FIRST 2 3 4 5 6 LAST > "$work/merged"
run_wt sync --all
for file in "$main/memory/note.md" "$outer/memory/note.md"; do
  cmp "$work/merged" "$file" || fail "wt sync did not merge the two changes in $file"
done

status=$(hook_status)
[ "$status" = 0 ] || fail "the hook stopped the removal of a worktree with nothing inside ($status): $(cat "$work/hook")"
git -C "$outer" worktree add -q --detach "$outer/inner" > "$work/out" 2>&1 || fail "git worktree add: $(cat "$work/out")"
status=$(hook_status)
# Any error of the hook gives 2 as well: the message says that it found the inner worktree.
if [ "$status" != 2 ] || ! grep -aqF "the worktree $outer/inner is inside the worktree $outer" "$work/hook"; then
  fail "the hook did not find the worktree inside the other one ($status): $(cat "$work/hook")"
fi
echo "PASS: $wt"

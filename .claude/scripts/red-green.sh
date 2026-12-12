#!/usr/bin/env bash
# red-green.sh <base ref> <test file...>
#
# Proves that a fix starts from a failing test. It runs the given test files, as they are in the
# current checkout, first on the code of <base ref> (they must fail) and then on the current
# checkout (they must pass). Run it from the root of the checkout, before the commit of the fix:
#
#   bash .claude/scripts/red-green.sh origin/master test/integration/init_test.rb
#
# Exit status: 0 only when the first run is red and the second is green; 1 otherwise; 64 on a
# usage error. The copy of the base code lives in ~/.claude/tmp and is removed at the end.
set -u

if [ $# -lt 2 ]; then
  echo "usage: red-green.sh <base ref> <test file...>" >&2
  exit 64
fi
base=$1
shift

root=$(git rev-parse --show-toplevel) || exit 1
if ! sha=$(git -C "$root" rev-parse --verify --quiet "$base^{commit}"); then
  echo "red-green: unknown ref: $base" >&2
  exit 64
fi
for file in "$@"; do
  if [ ! -f "$root/$file" ]; then
    echo "red-green: no such test file: $file" >&2
    exit 64
  fi
done

mkdir -p "$HOME/.claude/tmp"
tmp=$(mktemp -d "$HOME/.claude/tmp/red-green.XXXXXX") || exit 1
# Only a directory that this script created is removed.
trap 'case "$tmp" in "$HOME"/.claude/tmp/red-green.*) rm -rf -- "$tmp" ;; esac' EXIT

echo "[red-green] start: base ${sha:0:7}, tests: $*"
git -C "$root" archive "$sha" | tar -x -C "$tmp" || exit 1
# The tests of the checkout, with their helpers, on the code of the base.
mkdir -p "$tmp/test"
cp -r "$root/test/." "$tmp/test/"

# run <dir> <test file...>: the output of Minitest for the files, run from <dir>.
run() {
  local dir=$1
  shift
  ( cd "$dir" && mise exec -- bundle exec ruby -Ilib -Itest \
      -e 'files = ARGV.dup; ARGV.clear; files.each { load it }' "$@" 2>&1 )
}
summary() { grep -aE '^[0-9]+ runs, [0-9]+ assertions' | tail -1; }
failed_tests() { grep -aE '^[A-Za-z0-9_:]+#test_' | cut -c1-160 | sed 's/^/    /'; }

red_output=$(run "$tmp" "$@")
red_line=$(printf '%s\n' "$red_output" | summary)
green_output=$(run "$root" "$@")
green_line=$(printf '%s\n' "$green_output" | summary)

status=0
if [ -z "$red_line" ]; then
  # A test of a file that the base does not have cannot load there: that is a red run too.
  echo "[red-green] base:     the tests did not run to the end (red)"
  printf '%s\n' "$red_output" | tail -3 | cut -c1-200 | sed 's/^/    /'
elif printf '%s' "$red_line" | grep -q ' 0 failures, 0 errors'; then
  echo "[red-green] base:     $red_line"
  echo "[red-green] FAIL: no test fails on the base: the tests do not reproduce the defect"
  status=1
else
  echo "[red-green] base:     $red_line (red)"
  printf '%s\n' "$red_output" | failed_tests
fi

if printf '%s' "$green_line" | grep -q ' 0 failures, 0 errors'; then
  echo "[red-green] checkout: $green_line (green)"
else
  echo "[red-green] checkout: ${green_line:-the tests did not run to the end}"
  printf '%s\n' "$green_output" | grep -a -A12 -E 'Failure:|Error:' | head -40 | cut -c1-300 | sed 's/^/    /'
  [ -n "$green_line" ] || printf '%s\n' "$green_output" | tail -5 | cut -c1-300 | sed 's/^/    /'
  echo "[red-green] FAIL: the tests do not pass on the checkout: do not commit"
  status=1
fi

[ "$status" = 0 ] && echo "[red-green] PASS: red on ${sha:0:7}, green on the checkout"
exit "$status"

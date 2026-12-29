#!/usr/bin/env bash
# Compiles wt with Spinel, twice, for the integration tests (native.rb): <directory>/wt, as it is
# distributed, and <directory>/wt-points, the same code with the points of wt_points.rb.
# Usage: test/support/native_build.sh <spinel> <new directory> [options of spinel]
# Then: WT_NATIVE=<directory>/wt WT_NATIVE_POINTS=<directory>/wt-points mise exec -- bin/ptest
set -euo pipefail

if [ $# -lt 2 ]; then
  echo "Usage: $0 <spinel> <new directory> [options of spinel]" >&2
  exit 2
fi
spinel=$(realpath "$1")
out=$2
shift 2
root=$(cd "$(dirname "$0")/../.." && pwd)

# Both binaries come from one copy of the code and have the time before that copy: the tests refuse them
# when the code changed after it, also while Spinel was compiling.
mkdir "$out"
out=$(realpath "$out")
touch "$out/started"
mkdir "$out/src"
cp -r "$root/lib" "$root/exe" "$out/src/"
cat "$root/test/support/wt_points.rb" "$root/exe/wt" > "$out/src/wt_with_points.rb"

build() {
  echo "== $2 $(date +%T)"
  if ! (cd "$out/src" && "$spinel" "$1" -I lib -o "$out/$2" "${@:3}") > "$out/$2.log" 2>&1; then
    tail -20 "$out/$2.log"
    echo "FAIL: Spinel did not compile $2"
    exit 1
  fi
  touch -r "$out/started" "$out/$2"
}
build exe/wt wt "$@"
build wt_with_points.rb wt-points "$@"

if grep -aq WT_TEST_POINTS "$out/wt"; then
  echo "FAIL: $out/wt has the points of the tests"
  exit 1
fi
if ! grep -aq WT_TEST_POINTS "$out/wt-points"; then
  echo "FAIL: $out/wt-points has no points"
  exit 1
fi
"$out/wt" version
"$out/wt-points" version
echo "PASS: $out/wt and $out/wt-points"

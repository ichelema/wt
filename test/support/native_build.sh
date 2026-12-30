#!/usr/bin/env bash
# Compiles wt with Spinel, twice: <directory>/wt, as it is distributed, and <directory>/wt-points, the same
# code with the points of wt_points.rb, for the integration tests (native.rb). Then it checks wt alone
# (native_check.sh) and packs it: <directory>/wt-linux-x86_64.tar.gz, with its checksum in a .sha256 file.
# Usage: test/support/native_build.sh [--spinel <folder>] [--parallel] <new directory> [options of spinel]
#   --spinel    the source of Spinel, compiled. A missing folder is downloaded and compiled first, and the
#               next build can use it again. The default is <directory>/spinel.
#   --parallel  compiles the two binaries at the same time, with 4 GB of memory instead of 2.
# Then: WT_NATIVE=<directory>/wt WT_NATIVE_POINTS=<directory>/wt-points mise exec -- bin/ptest
set -euo pipefail

# The commit of Spinel that compiles wt. No other file of the repository names it.
SPINEL_COMMIT=9f834233c61d6791301fb4ae8fd6c29f41bc1cd1
ARCHIVE=wt-linux-x86_64.tar.gz

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

source=
parallel=
while [ $# -ge 2 ]; do
  case $1 in
    --spinel) source=$(realpath -m "$2"); shift 2 ;;
    --parallel) parallel=1; shift ;;
    *) break ;;
  esac
done
if [ $# -lt 1 ] || [[ $1 == -* ]]; then
  echo "Usage: $0 [--spinel <folder>] [--parallel] <new directory> [options of spinel]" >&2
  exit 2
fi
# Without the variables that an alias of Git or `git rebase -x` passes on: they name another repository.
unset $(git rev-parse --local-env-vars)
out=$1
shift
root=$(cd "$(dirname "$0")/../.." && pwd)

# Both binaries come from one copy of the code and have the time before that copy: the tests refuse them
# when the code changed after it, also while Spinel was compiling.
mkdir "$out"
out=$(realpath "$out")
touch "$out/started"
mkdir "$out/src"
cp -r "$root/lib" "$root/exe" "$out/src/"
cat "$root/test/support/wt_points.rb" "$root/exe/wt" > "$out/src/wt_with_points.rb"

# Runs a command with its output in the log <directory>/<name>.log: logged <name> <command...>
logged() {
  echo "== $1 $(date +%T)"
  "${@:2}" > "$out/$1.log" 2>&1 || {
    tail -20 "$out/$1.log"
    fail "$1: see $out/$1.log"
  }
}

source=${source:-$out/spinel}
spinel="$source/bin/spinel"
if [ ! -e "$source" ]; then
  logged spinel-clone git clone --filter=blob:none --no-checkout https://github.com/matz/spinel "$source"
  logged spinel-checkout git -C "$source" checkout --detach "$SPINEL_COMMIT"
  logged spinel-deps make -C "$source" deps
  logged spinel-make make -C "$source" -j"$(nproc)"
fi
[ -x "$spinel" ] || fail "$source is not the source of Spinel, compiled"
# `spinel --version` names its commit in short: spinel 2026.12.22+7665 (9f834233c) [gcc 13.3.0 (cc)]
version=$("$spinel" --version)
commit=$(sed -nE 's/^[^(]*\(([0-9a-f]{7,40})\).*/\1/p' <<< "$version")
if [ -z "$commit" ] || [[ $SPINEL_COMMIT != "$commit"* ]]; then
  fail "wt is compiled with Spinel $SPINEL_COMMIT, not with $version"
fi
echo "$version"
[ -f "$source/packages/optparse/BSDL" ] || fail "$source has no licenses"

build() {
  logged "$2" env -C "$out/src" "$spinel" "$1" -I lib -o "$out/$2" "${@:3}"
  touch -r "$out/started" "$out/$2"
}
if [ -n "$parallel" ]; then
  build exe/wt wt "$@" &
  wt=$!
  build wt_with_points.rb wt-points "$@" &
  points=$!
  # Both end before the script stops, and each one has said why it failed.
  failed=
  wait "$wt" || failed=1
  wait "$points" || failed=1
  [ -z "$failed" ] || exit 1
else
  build exe/wt wt "$@"
  build wt_with_points.rb wt-points "$@"
fi

if grep -aq WT_TEST_POINTS "$out/wt"; then
  fail "$out/wt has the points of the tests"
fi
if ! grep -aq WT_TEST_POINTS "$out/wt-points"; then
  fail "$out/wt-points has no points"
fi
"$out/wt-points" version
"$root/test/support/native_check.sh" "$out/wt"

# The binary holds code of others: their licenses ask for these notices.
mkdir "$out/package"
cp -p "$out/wt" "$root/LICENSE" "$out/package/"
{
  printf 'The binary wt contains the runtime of Spinel (https://github.com/matz/spinel):\n\n'
  cat "$source/LICENSE"
  printf '\nThat runtime contains code of mruby (https://github.com/mruby/mruby), under the same terms:\n\n'
  printf 'Copyright (c) 2010- mruby developers\n'
  printf '\nIt also contains libraries of Ruby (https://github.com/ruby/ruby), such as optparse:\n\n'
  cat "$source/packages/optparse/BSDL"
} > "$out/package/LICENSE.third-party"
tar -C "$out/package" --owner=0 --group=0 --numeric-owner -czf "$out/$ARCHIVE" wt LICENSE LICENSE.third-party
(cd "$out" && sha256sum "$ARCHIVE" > "$ARCHIVE.sha256")
cat "$out/$ARCHIVE.sha256"
echo "wt needs $(objdump -T "$out/wt" | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -1)"
echo "PASS: $out/$ARCHIVE, $out/wt and $out/wt-points"

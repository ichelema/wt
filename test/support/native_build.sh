#!/usr/bin/env bash
# Compiles wt with Spinel, twice: <directory>/wt, as it is distributed, and <directory>/wt-points, the same
# code with the points of wt_points.rb, for the integration tests (native.rb). Then it checks wt alone
# (native_check.sh) and packs it: <directory>/wt-linux-x86_64.tar.gz, with its checksum in a .sha256 file.
# Usage: test/support/native_build.sh [--spinel <spinel>] <new directory> [options of spinel]
#   Without --spinel it downloads Spinel into <directory>/spinel and compiles it first.
# Then: WT_NATIVE=<directory>/wt WT_NATIVE_POINTS=<directory>/wt-points mise exec -- bin/ptest
set -euo pipefail

# The commit of Spinel that compiles wt. No other file of the repository names it.
SPINEL_COMMIT=9f834233c61d6791301fb4ae8fd6c29f41bc1cd1
ARCHIVE=wt-linux-x86_64.tar.gz

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

spinel=
if [ "${1:-}" = --spinel ] && [ $# -ge 2 ]; then
  spinel=$(realpath "$2")
  shift 2
fi
if [ $# -lt 1 ] || [[ $1 == -* ]]; then
  echo "Usage: $0 [--spinel <spinel>] <new directory> [options of spinel]" >&2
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

if [ -z "$spinel" ]; then
  logged spinel-clone git clone --filter=blob:none --no-checkout https://github.com/matz/spinel "$out/spinel"
  logged spinel-checkout git -C "$out/spinel" checkout --detach "$SPINEL_COMMIT"
  logged spinel-deps make -C "$out/spinel" deps
  logged spinel-make make -C "$out/spinel" -j"$(nproc)"
  spinel="$out/spinel/bin/spinel"
fi
# `spinel --version` names its commit in short: spinel 2026.12.22+7665 (9f834233c) [gcc 13.3.0 (cc)]
version=$("$spinel" --version)
commit=$(sed -nE 's/^[^(]*\(([0-9a-f]{7,40})\).*/\1/p' <<< "$version")
if [ -z "$commit" ] || [[ $SPINEL_COMMIT != "$commit"* ]]; then
  fail "wt is compiled with Spinel $SPINEL_COMMIT, not with $version"
fi
echo "$version"
# The licenses are in the source of Spinel.
source=${spinel%/bin/spinel}
[ -f "$source/packages/optparse/BSDL" ] || fail "$spinel is not in the source of Spinel"

build() {
  logged "$2" env -C "$out/src" "$spinel" "$1" -I lib -o "$out/$2" "${@:3}"
  touch -r "$out/started" "$out/$2"
}
build exe/wt wt "$@"
build wt_with_points.rb wt-points "$@"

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

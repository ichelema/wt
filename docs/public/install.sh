#!/bin/sh
# Installs or updates wt, compiled for Linux x86-64, in ~/.local/bin:
#
#   curl -fsSL https://ichelema.github.io/wt/install.sh | sh
#
# It downloads the latest release from GitHub, checks its SHA-256 checksum and starts the new wt once
# before it replaces the installed one. Git and Unison are not installed.
set -eu

say() { printf '%s\n' "$*"; }
fail() { say "wt: $*" >&2; exit 1; }
need() { command -v "$1" > /dev/null 2>&1 || fail "the installation needs $1"; }

# A function called by the last line: sh does nothing when the download of this script stops halfway.
main() {
  need curl
  need tar
  need sha256sum
  gem="install the gem instead: https://ichelema.github.io/wt/#gem"
  [ "$(uname -s)" = Linux ] || fail "no binary for $(uname -s), $gem"
  [ "$(uname -m)" = x86_64 ] || fail "no binary for $(uname -m), $gem"

  archive=wt-linux-x86_64.tar.gz
  release=https://github.com/ichelema/wt/releases/latest/download
  bin=$HOME/.local/bin
  mkdir -p "$bin"
  # In the folder of wt, because the last step must be a rename: a hook that starts wt during an update
  # finds the old one or the new one.
  tmp=$(mktemp -d "$bin/.wt-install.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' HUP INT TERM

  say "Downloading wt..."
  curl -fsSL -o "$tmp/$archive" "$release/$archive" || fail "cannot download $release/$archive"
  curl -fsSL -o "$tmp/$archive.sha256" "$release/$archive.sha256" || fail "cannot download $release/$archive.sha256"
  (cd "$tmp" && sha256sum -c "$archive.sha256") > /dev/null 2>&1 || fail "the checksum of $archive does not match: try again"
  tar -xzf "$tmp/$archive" -C "$tmp" wt
  version=$("$tmp/wt" version) || fail "the binary needs glibc 2.38 or later and does not start here, $gem"
  mv -f "$tmp/wt" "$bin/wt"

  say "Installed $version in $bin"
  found=$(command -v wt || true)
  case $found in
    "$bin/wt") ;;
    "") say "$bin is not in your PATH: log in again, or add it in the startup file of your shell." ;;
    *) say "Your shell runs another wt, $found: remove it, or put $bin before it in your PATH." ;;
  esac
}

main

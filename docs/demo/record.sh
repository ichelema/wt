#!/usr/bin/env bash
# Records demo.tape in a temporary repository, with the installed wt, and writes ../src/assets/demo.svg.
# Usage: record.sh [path of evp]
set -euo pipefail

evp=$(realpath "$(command -v "${1:-evp}")")
here=$(cd "$(dirname "$0")" && pwd)
# The path is in the recording. mkdir fails when it exists already.
tmp=/tmp/demo
mkdir "$tmp"
trap 'rm -rf /tmp/demo' EXIT

export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1 PS1='\[\e[1;34m\]acme\[\e[0m\] \[\e[31m\]❯\[\e[0m\] '
mkdir -p "$HOME" "$tmp/acme/memory"
git config --global user.name demo
git config --global user.email demo@example.com
git config --global init.defaultBranch main

cd "$tmp/acme"
git init -q
echo '# acme' > README.md
git add README.md
git commit -qm 'Initial commit'
echo '# Rules' > CLAUDE.md
echo '# Handoff' > handoff.md
echo '# Decisions' > memory/decisions.md

"$evp" --output "$tmp/demo.svg" "$here/demo.tape"
mv "$tmp/demo.svg" "$here/../src/assets/demo.svg"
echo "PASS: src/assets/demo.svg"

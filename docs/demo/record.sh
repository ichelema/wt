#!/usr/bin/env bash
# Records the tapes of this folder with the installed wt, and writes ../src/assets/demos/<name>.svg.
# Usage: record.sh <path of evp> [name...]
# evp (https://github.com/HalFrgrd/evp) plays VHS tapes on libghostty. Each tape runs in its own
# bubblewrap sandbox: no network, no home, and a new /tmp, where scene.sh prepares the repository.
set -euo pipefail

evp=$(realpath "$1")
shift
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$here/../src/assets/demos")
ruby=$(dirname "$(dirname "$(command -v wt)")")
mkdir -p "$out"

if (($# == 0)); then
  set -- "$here"/*.tape
  set -- "${@##*/}"
  set -- "${@%.tape}"
fi

record() {
  bwrap --ro-bind / / --tmpfs /home --tmpfs /tmp --dev /dev --proc /proc \
    --ro-bind "$(realpath "$ruby")" "$ruby" --ro-bind "$evp" /tmp/evp \
    --ro-bind "$here" /tmp/tapes --bind "$out" /tmp/out \
    --unshare-all --die-with-parent --clearenv \
    --setenv PATH "$ruby/bin:/usr/bin" --setenv LANG en_US.UTF-8 --setenv TERM xterm-256color \
    --chdir /tmp bash /tmp/tapes/scene.sh "$1"
}

pids=()
for name; do
  [[ $name == common ]] && continue
  record "$name" &
  pids+=($!)
done
status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
((status == 0)) && echo PASS || echo FAIL
exit "$status"

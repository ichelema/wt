#!/usr/bin/env bash
# Verify of the phase 7 batches on the installed gem. Batch 7a (ICH-800, ICH-801): wt diff (groups A
# to D) and wt log (groups E to J).
# Usage: fase7.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 10 of .claude/skills/verify/SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
F="$V/f7"
mkdir -p "$F/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0
UNISON_BEFORE=$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)

# The array WTX (NAME=value) adds variables to one command.
WTX=()
wtenv() { env -i HOME="$F/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "${WTX[@]}" "$@"; }
ko() { echo "KO  $1"; sed "s|$REAL/||g; s/^/    out| /" "$V/out" | head -20; sed "s|$REAL/||g; s/^/    err| /" "$V/err" | head -12; }
# run <label> <exit> <text expected in stdout or stderr, or ''> <dir> <command...>
run() {
  local label=$1 want=$2 needle=$3 dir=$4; shift 4
  ( cd "$dir" && wtenv "$@" ) >"$V/out" 2>"$V/err"
  local code=$?
  N=$((N + 1))
  if [ "$code" = "$want" ] && { [ -z "$needle" ] || grep -qF -- "$needle" "$V/out" "$V/err"; } && ! grep -qE "\.rb:[0-9]+:in " "$V/err"; then
    OKN=$((OKN + 1)); echo "ok  $label (exit=$code)"
  else
    ko "$label: exit=$code, atteso $want con «$needle»"
  fi
}
check() { local label=$1 want=$2 needle=$3 dir=$4; shift 4; run "$label" "$want" "$needle" "$dir" wt "$@"; }
expect() { local label=$1; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then OKN=$((OKN + 1)); echo "ok  $label"; else echo "KO  $label"; fi; }
newrepo() { git init -q -b master "$1"; git -C "$1" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init; }
section() { echo; echo "=== $*"; }
nohook() { git -C "$1" -c core.hooksPath=/dev/null worktree add -q "${@:2}"; }
# The fingerprint of a directory: names, sizes, modes, times and content.
print() { ( cd "$1" && { find . -printf '%p %s %m %T@ %C@\n' | LC_ALL=C sort; find . -type f -exec sha256sum {} + | LC_ALL=C sort; } | sha256sum ); }
has() { grep -qF -- "$1" "$V/out"; }
hasnt() { ! grep -qF -- "$1" "$V/out"; }

R="$F/repo"; W="$R/.claude/worktrees"
newrepo "$R"; mkdir -p "$R/memory"; echo "# hub" > "$R/CLAUDE.md"; echo a > "$R/memory/a.md"; echo d > "$R/memory/d.md"; printf 'b\0' > "$R/memory/b.bin"

section "A. CLI di wt diff"
check "help elenca diff" 0 "diff <file> [--worktree <path>]" "$V/cwd" help
check "help diff: rimanda a --manual" 0 "only --manual marks the versions as analyzed" "$V/cwd" help diff
check "diff senza file: 64" 64 "missing <file>" "$R" diff
check "diff con due file: 64" 64 "unexpected argument 'b'" "$R" diff a b
check "diff --json: 64" 64 "invalid option: --json" "$R" diff a --json
check "diff senza wt init: 20" 20 "run 'wt init'" "$R" diff CLAUDE.md
check "diff fuori da Git: 20" 20 "wt: " "$V/cwd" diff CLAUDE.md
check "init" 0 "Initialized wt" "$R" init
nohook "$R" --detach "$W/a"; check "sync --all registra a" 0 "[REGISTERED]" "$R" sync --all
check "diff di un file senza conflitto: 20" 20 "no open conflict for memory/a.md" "$W/a" diff memory/a.md

section "B. Le due differenze dalla base, in sola lettura"
echo "versione hub" > "$R/memory/a.md"; echo "versione worktree" > "$W/a/memory/a.md"
rm "$R/memory/d.md"; echo "d cambiato" > "$W/a/memory/d.md"
printf 'hub\0\033[31m' > "$R/memory/b.bin"; printf 'wt\0' > "$W/a/memory/b.bin"
check "sync: tre conflitti, 10" 10 "memory/a.md (merge conflict)" "$W/a" sync
P0=$(print "$R/.git/unison"); M0=$(print "$R/memory"); W0=$(print "$W/a/memory")
check "diff dal worktree: 0" 0 "--- base/memory/a.md" "$W/a" diff memory/a.md
expect "base verso hub e verso worktree" test "$(grep -E '^(---|\+\+\+|[-+][a-z])' "$V/out" | tr '\n' '|')" = "--- base/memory/a.md|+++ hub/memory/a.md|-a|+versione hub|--- base/memory/a.md|+++ worktree/memory/a.md|-a|+versione worktree|"
expect "l'ultima riga rimanda a --manual" test "$(tail -1 "$V/out")" = "action: wt resolve memory/a.md --worktree $REAL/f7/repo/.claude/worktrees/a --manual"
check "diff dall'hub senza --worktree: 64 con il comando" 64 "wt diff memory/a.md --worktree" "$R" diff memory/a.md
check "diff dall'hub con --worktree: 0" 0 "+++ worktree/memory/a.md" "$R" diff memory/a.md --worktree "$W/a"
check "lato cancellato: 0 con una riga" 0 "hub: no file (deleted, or never there)" "$W/a" diff memory/d.md
check "file non di testo: 0 con una riga" 0 "hub: not a text file, 9 bytes" "$W/a" diff memory/b.bin
expect "nessun byte binario o di controllo su stdout" bash -c "! LC_ALL=C grep -qP '[\x00-\x08\x0b-\x1f\x80-\xff]' '$V/out'"
expect "stato di wt invariato" test "$(print "$R/.git/unison")" = "$P0"
expect "repliche invariate" test "$(print "$R/memory")$(print "$W/a/memory")" = "$M0$W0"
check "resolve --root dopo wt diff: ancora 10" 10 "--manual" "$W/a" resolve memory/a.md --root

section "C. Lock occupato e configurazione Git dell'utente"
( exec 9>>"$R/.git/unison/sync.lock"; flock 9; sleep 20 ) & LOCKER=$!
sleep 0.5; T0=$(date +%s)
check "diff con il lock occupato: 0" 0 "--- base/memory/a.md" "$W/a" diff memory/a.md
expect "diff non aspetta il lock" test $(( $(date +%s) - T0 )) -lt 10
pkill -P "$LOCKER" sleep; wait "$LOCKER" 2>/dev/null
cp "$V/out" "$F/plain"
printf '#!/bin/sh\necho EXTERNAL\n' > "$F/ext"; chmod 755 "$F/ext"; mkdir -p "$F/xdg/git"; echo '* -diff' > "$F/xdg/git/attributes"
printf '[diff]\n external = %s\n noprefix = true\n context = 0\n[color]\n ui = always\n[core]\n autocrlf = true\n' "$F/ext" > "$F/gitconfig"
WTX=(GIT_CONFIG_GLOBAL="$F/gitconfig" XDG_CONFIG_HOME="$F/xdg" GIT_EXTERNAL_DIFF="$F/ext" GIT_DIFF_OPTS=--unified=0 GIT_TRACE=1)
check "diff con una configurazione ostile: 0" 0 "" "$W/a" diff memory/a.md
expect "l'output non cambia" cmp -s "$V/out" "$F/plain"
WTX=()

section "D. Replica cambiata, copia alterata, ambiente ostile"
echo "ancora" > "$W/a/memory/a.md"
check "replica cambiata: avviso" 0 "the file changed in the worktree after wt recorded these versions: run 'wt sync'" "$W/a" diff memory/a.md
expect "mostra la versione registrata" has "+versione worktree"
SHA=$(printf 'versione hub\n' | sha256sum | cut -d' ' -f1)
COPY=$(find "$R/.git/unison/conflicts" -name "$SHA"); cp "$COPY" "$F/copy"; echo alterata > "$COPY"
check "copia del registro alterata: 20" 20 "is missing or was changed" "$W/a" diff memory/a.md
cat "$F/copy" > "$COPY"
S="$F/caffè"; NU=$'caf\xE9.md'; newrepo "$S"; mkdir -p "$S/memory"; echo è > "$S/memory/$NU"; echo è > "$S/memory/perché.md"
check "repository non ASCII: init" 0 "Initialized wt" "$S" init
nohook "$S" --detach "$F/wörk"; check "repository non ASCII: sync" 0 "[REGISTERED]" "$S" sync --all
for name in "$NU" perché.md; do echo ù > "$S/memory/$name"; echo ò > "$F/wörk/memory/$name"; done
check "repository non ASCII: conflitti" 10 "memory/perché.md" "$F/wörk" sync
check "percorso e contenuto non ASCII senza locale: 0" 0 "+ù" "$F/wörk" diff memory/perché.md
WTX=(GIT_DIR="$S/.git")
check "nome non UTF-8 con GIT_DIR ereditata: 0" 0 "+ò" "$F/wörk" diff "memory/$NU"
WTX=()
run "diff da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone7 && cd gone7 && rmdir ../gone7 && exec wt diff memory/a.md'

section "Z. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$F/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

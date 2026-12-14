#!/usr/bin/env bash
# Verify of the phase 5 batches on the installed gem. Batch 5a (ICH-739): the registry of the
# conflicts in .git/unison/conflicts/ and wt conflicts.
# Usage: fase5.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 8 of SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
mkdir -p "$V/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0
UNISON_BEFORE=$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)

wtenv() { env -i HOME="$V/home" PATH="${WTPATH:-$DEF}" GEM_HOME="$V/gh" GEM_PATH="$V/gh" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "$@"; }
ko() { echo "KO  $1"; sed "s|$REAL/||g; s/^/    out| /" "$V/out" | head -12; sed "s|$REAL/||g; s/^/    err| /" "$V/err" | head -12; }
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
# The ids of the entries, sorted; the fingerprint of the registry (names, sizes, modes, mtimes).
ids() { LC_ALL=C ls -A "$1/.git/unison/conflicts" | grep -E '^c-[0-9a-f]{8}$' | tr '\n' ' '; }
registry() { ( cd "$1/.git/unison/conflicts" && find . -printf '%p %s %m %T@\n' | LC_ALL=C sort | sha256sum ); }
# meta <repo> <id> <ruby expression on the hash m>
meta() { "$RB/ruby" -rjson -e 'm = JSON.parse(File.read(ARGV[0])); puts eval(ARGV[1])' "$1/.git/unison/conflicts/$2/metadata.json" "$3"; }
idline() { grep -a '^  id: ' "$V/out" | head -1 | sed 's/^  id: //'; }

R="$V/f5/repo"; W="$R/.claude/worktrees"
mkdir -p "$V/f5"; newrepo "$R"
mkdir -p "$R/memory"; echo "# hub" > "$R/CLAUDE.md"; echo a > "$R/memory/a.md"; echo b > "$R/memory/b.md"

section "A. CLI di wt conflicts"
check "help elenca conflicts" 0 "conflicts [--all] [--worktree <path>] [--json]" "$V/cwd" help
check "help conflicts: nota senza lock" 0 "takes no lock" "$V/cwd" help conflicts
check "conflicts --help" 0 "Usage: wt conflicts" "$V/cwd" conflicts --help
check "conflicts fuori da Git: 20" 20 "wt: " "$V/cwd" conflicts
check "conflicts senza wt init: 20 con wt init" 20 "run 'wt init'" "$R" conflicts
check "conflicts --json senza wt init: 20 in JSON" 20 '"code":20' "$R" conflicts --json
check "init" 0 "Initialized wt" "$R" init
check "conflicts --bogus: 64" 64 "invalid option: --bogus" "$R" conflicts --bogus
check "conflicts con un argomento: 64" 64 "unexpected argument 'x'" "$R" conflicts x
check "conflicts --all --worktree: 64" 64 "cannot be used together" "$R" conflicts --all --worktree "$R"
check "conflicts --worktree senza valore: 64" 64 "missing argument" "$R" conflicts --worktree
check "conflicts --dry-run: 64" 64 "invalid option: --dry-run" "$R" conflicts --dry-run
check "conflicts vuoto nell'hub: 0" 0 "No open conflicts" "$R" conflicts

section "B. T08: conflitto registrato con le due versioni"
nohook "$R" --detach "$W/feat"
check "sync --all registra feat" 0 "[REGISTERED]" "$R" sync --all
echo "versione hub" > "$R/memory/a.md"; echo "versione worktree" > "$W/feat/memory/a.md"
check "sync nel worktree: 10 con la riga id" 10 "  id: c-" "$W/feat" sync
ID=$(idline)
expect "riga [CONFLICT] seguita dall'id" grep -qxF -A1 "[CONFLICT] .claude/worktrees/feat: memory/a.md (contents changed on both sides)" "$V/out"
expect "originali intatti (hub)" test "$(cat "$R/memory/a.md")" = "versione hub"
expect "originali intatti (worktree)" test "$(cat "$W/feat/memory/a.md")" = "versione worktree"
expect "una sola voce con quell'id" test "$(ids "$R")" = "$ID "
expect "metadata: stato open, base non disponibile" test "$(meta "$R" "$ID" '[m["status"], m["base"]["available"], m["kind"]].join(" ")')" = "open false contents changed on both sides"
expect "metadata: percorso in Base64" test "$(meta "$R" "$ID" 'm["path"].unpack1("m0")')" = "memory/a.md"
expect "copia dell'hub con il suo SHA-256" test -f "$R/.git/unison/conflicts/$ID/files/$(printf 'versione hub\n' | sha256sum | cut -c1-64)"
expect "copia del worktree con il suo SHA-256" test -f "$R/.git/unison/conflicts/$ID/files/$(printf 'versione worktree\n' | sha256sum | cut -c1-64)"
expect "voce privata (0700)" test "$(stat -c %a "$R/.git/unison/conflicts/$ID")" = 700
expect "copie private (0600)" test "$(stat -c %a "$R/.git/unison/conflicts/$ID/files/"* | sort -u)" = 600
check "conflicts nel worktree: la voce" 0 "[CONFLICT] .claude/worktrees/feat: memory/a.md (contents changed on both sides)" "$W/feat" conflicts
expect "conflicts nel worktree: id e data" grep -qE "^  opened: [0-9]{4}-" "$V/out"
check "conflicts nell'hub (= --all): la voce" 0 "  id: $ID" "$R" conflicts
check "conflicts --json: un documento" 0 "\"id\":\"$ID\"" "$R" conflicts --json
expect "conflicts --json si legge" "$RB/ruby" -rjson -e 'd = JSON.parse(File.read(ARGV[0])); exit(d["conflicts"].size == 1 && d["conflicts"][0]["snapshots"].size == 1 && d["code"] == 0 ? 0 : 1)' "$V/out"
check "sync --json: campo id nel conflitto" 10 "\"id\":\"$ID\"" "$W/feat" sync --json
check "conflicts --worktree feat dall'hub" 0 "  id: $ID" "$R" conflicts --worktree .claude/worktrees/feat
check "conflicts --worktree dell'hub: 20" 20 "the main worktree has no pair" "$R" conflicts --worktree "$R"

section "C. Identità: stesso id su più sync"
REG=$(registry "$R")
check "seconda sync: 10, stesso id" 10 "  id: $ID" "$W/feat" sync
check "sync --all dall'hub: 10, stesso id" 10 "  id: $ID" "$R" sync --all
expect "una sola voce dopo tre sync" test "$(ids "$R")" = "$ID "
expect "registro identico (nessuna istantanea nuova)" test "$REG" = "$(registry "$R")"

section "D. Istantanea nuova quando una replica cambia"
echo "worktree, seconda versione" > "$W/feat/memory/a.md"
check "sync dopo il cambio: 10, stesso id" 10 "  id: $ID" "$W/feat" sync
expect "due istantanee" test "$(meta "$R" "$ID" 'm["snapshots"].size')" = 2
expect "tre copie: le due versioni del worktree restano" test "$(ls "$R/.git/unison/conflicts/$ID/files" | wc -l)" = 3

section "E. Chiusura automatica"
cp "$R/memory/a.md" "$W/feat/memory/a.md"
check "repliche rese uguali: sync 0" 0 "synchronization complete" "$W/feat" sync
expect "voce resolved con la data" test "$(meta "$R" "$ID" '[m["status"], m["resolved"].to_s.size].join(" ")')" = "resolved 20"
expect "cartella e copie restano" test "$(ls "$R/.git/unison/conflicts/$ID/files" | wc -l)" = 3
check "conflicts dopo la chiusura: vuoto" 0 "No open conflicts" "$R" conflicts
echo "hub 3" > "$R/memory/a.md"; echo "wt 3" > "$W/feat/memory/a.md"
check "nuovo conflitto sullo stesso file: id nuovo" 10 "  id: c-" "$W/feat" sync
ID2=$(idline)
expect "il nuovo id è diverso" test "$ID2" != "$ID"
cp "$R/memory/a.md" "$W/feat/memory/a.md"; check "chiude il secondo" 0 "" "$W/feat" sync

section "F. T09: lato assente, vuoto, add/add"
rm "$R/memory/b.md"; echo "b cambiato" > "$W/feat/memory/b.md"
check "delete/modify (hub cancella): 10" 10 "memory/b.md (conflicting updates)" "$W/feat" sync
IDB=$(idline)
expect "lato hub assente" test "$(meta "$R" "$IDB" 'm["snapshots"][0]["hub"]["type"]')" = missing
expect "lato worktree file" test "$(meta "$R" "$IDB" 'm["snapshots"][0]["worktree"]["type"]')" = file
cp "$W/feat/memory/b.md" "$R/memory/b.md"; check "chiude b" 0 "" "$W/feat" sync
echo nuovo-hub > "$R/memory/n.md"; echo nuovo-wt > "$W/feat/memory/n.md"
check "add/add: 10" 10 "memory/n.md (contents changed on both sides)" "$W/feat" sync
rm "$R/memory/n.md" "$W/feat/memory/n.md"; check "chiude n" 0 "" "$W/feat" sync
echo e > "$R/memory/e.md"; check "sync e" 0 "" "$W/feat" sync
rm "$R/memory/e.md"; : > "$W/feat/memory/e.md"
check "file vuoto contro cancellato: 10" 10 "memory/e.md" "$W/feat" sync
IDE=$(idline)
expect "vuoto: file di 0 byte con hash" test "$(meta "$R" "$IDE" 's = m["snapshots"][0]["worktree"]; [s["type"], s["size"], s["sha256"][0, 8]].join(" ")')" = "file 0 e3b0c442"
expect "cancellato: missing" test "$(meta "$R" "$IDE" 'm["snapshots"][0]["hub"]["type"]')" = missing
rm "$W/feat/memory/e.md"; check "chiude e" 0 "" "$W/feat" sync

section "G. Nessuna chiusura falsa sotto una cartella"
mkdir -p "$R/memory/d"; echo x > "$R/memory/d/x.md"; check "sync d" 0 "" "$W/feat" sync
echo hub-x > "$R/memory/d/x.md"; echo wt-x > "$W/feat/memory/d/x.md"
check "conflitto su memory/d/x.md" 10 "memory/d/x.md" "$W/feat" sync
IDX=$(idline)
rm -rf "$R/memory/d"
check "cartella cancellata nell'hub: Unison nomina solo memory/d" 10 "memory/d (conflicting updates)" "$W/feat" sync
expect "la voce di memory/d/x.md resta aperta" test "$(meta "$R" "$IDX" 'm["status"]')" = open
IDD=$(idline)
expect "memory/d ha una voce sua con il lato hub assente" test "$(meta "$R" "$IDD" '[m["snapshots"][0]["hub"]["type"], m["snapshots"][0]["worktree"]["type"]].join(" ")')" = "missing directory"
check "conflicts: due voci aperte" 0 "memory/d/x.md" "$W/feat" conflicts

section "H. Simulazione e wt status non scrivono"
REG=$(registry "$R")
check "sync --dry-run: 10 con l'id della voce" 10 "  id: $IDD" "$W/feat" sync --dry-run
check "status: 10 con l'id" 10 "  id: $IDD" "$R" status
check "status --json: campo id" 10 "\"id\":\"$IDD\"" "$R" status --json
check "conflicts due volte" 0 "" "$R" conflicts
expect "registro identico (mtime compresi)" test "$REG" = "$(registry "$R")"
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n' > "$R/.git/unison/config.yml"
flock "$R/.git/unison/sync.lock" sleep 4 & LOCKER=$!
sleep 0.5; T0=$(date +%s%N)
check "conflicts con il lock tenuto: 0" 0 "memory/d/x.md" "$R" conflicts
expect "conflicts con il lock tenuto: meno di 2 s" test $(( ($(date +%s%N) - T0) / 1000000 )) -lt 2000
check "sync con il lock tenuto (timeout 0): 11" 11 "another wt process holds the lock" "$W/feat" sync
wait "$LOCKER"
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 30\n' > "$R/.git/unison/config.yml"
expect "registro identico dopo il timeout" test "$REG" = "$(registry "$R")"

section "I. T35: coppia cancellata, voci restano"
nohook "$R" --detach "$W/tmp35"
check "registra tmp35 (10 per il conflitto aperto di feat)" 10 "[REGISTERED] .claude/worktrees/tmp35" "$R" sync --all
echo "hub 35" > "$R/CLAUDE.md"; echo "wt 35" > "$W/tmp35/CLAUDE.md"
check "conflitto in tmp35" 10 "CLAUDE.md" "$W/tmp35" sync
ID35=$(idline)
git -C "$R" worktree remove --force "$W/tmp35"
check "sync nell'hub cancella la coppia orfana" 10 "[DELETED]" "$R" sync --all
expect "la voce di tmp35 resta" test -f "$R/.git/unison/conflicts/$ID35/metadata.json"
check "conflicts --all: [MISSING]" 0 "[MISSING] .claude/worktrees/tmp35: CLAUDE.md" "$R" conflicts --all
check "conflicts --json: missing true" 0 '"missing":true' "$R" conflicts --json

section "J. Voce non valida"
mkdir -p "$R/.git/unison/conflicts/c-00000000"; echo "{" > "$R/.git/unison/conflicts/c-00000000/metadata.json"
check "conflicts con una voce rotta: 20 e le altre elencate" 20 "[ERROR] $REAL/f5/repo/.git/unison/conflicts/c-00000000/metadata.json" "$R" conflicts
expect "le altre voci restano nell'elenco" grep -qF "  id: $IDD" "$V/out"
BROKEN=$(sha256sum "$R/.git/unison/conflicts/c-00000000/metadata.json")
check "sync con la voce rotta: non la tocca" 10 "  id: $IDD" "$W/feat" sync
expect "voce rotta invariata" test "$BROKEN" = "$(sha256sum "$R/.git/unison/conflicts/c-00000000/metadata.json")"
rm -rf "$R/.git/unison/conflicts/c-00000000"
mkdir "$R/.git/unison/conflicts/.new-0123456789abcdef"
check "residuo .new-*: ignorato da conflicts" 0 "" "$R" conflicts
check "residuo .new-*: cancellato dalla sync" 10 "" "$W/feat" sync
expect "residuo cancellato" test ! -e "$R/.git/unison/conflicts/.new-0123456789abcdef"

section "K. Ambiente ostile"
nohook "$R" --detach "$W/$(printf 'caf\xe9')"
check "registra il worktree non UTF-8" 10 "" "$R" sync --all
NU="$W/$(printf 'caf\xe9')"
printf 'hub \xe9\n' > "$R/memory/$(printf 'n\xe9.md')"; check "propaga il file non UTF-8" 10 "" "$R" sync --all
printf 'uno\n' > "$R/memory/$(printf 'n\xe9.md')"; printf 'due\n' > "$NU/memory/$(printf 'n\xe9.md')"
check "conflitto su un nome non UTF-8: 10 con id" 10 "  id: c-" "$NU" sync
IDN=$(idline)
check "conflicts testo: i byte restano" 0 "$(printf 'memory/n\xe9.md')" "$NU" conflicts
check "conflicts --json: U+FFFD" 0 'memory/n�.md' "$NU" conflicts --json
expect "JSON con U+FFFD si legge" "$RB/ruby" -rjson -e 'JSON.parse(File.read(ARGV[0]))' "$V/out"
check "terza sync: stesso id" 10 "  id: $IDN" "$NU" sync
run "conflicts con GIT_DIR ereditata di un altro worktree" 0 "memory/d/x.md" "$W/feat" env GIT_DIR="$R/.git" wt conflicts --all
run "conflicts da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone && cd gone && rmdir ../gone && exec wt conflicts'
check "conflicts da una sottocartella del worktree" 0 "" "$W/feat/memory" conflicts

section "Z. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

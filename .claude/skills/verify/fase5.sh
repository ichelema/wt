#!/usr/bin/env bash
# Verify of the phase 5 batches on the installed gem. Batch 5a (ICH-739): the registry of the
# conflicts in .git/unison/conflicts/ and wt conflicts. Batch 5b (ICH-740, ICH-741): the three-way
# merge helper and the leftovers of an interrupted merge (groups L to O).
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
expect "riga [CONFLICT] seguita dall'id" grep -qxF -A1 "[CONFLICT] .claude/worktrees/feat: memory/a.md (merge conflict)" "$V/out"
expect "originali intatti (hub)" test "$(cat "$R/memory/a.md")" = "versione hub"
expect "originali intatti (worktree)" test "$(cat "$W/feat/memory/a.md")" = "versione worktree"
expect "una sola voce con quell'id" test "$(ids "$R")" = "$ID "
expect "metadata: stato open, base disponibile, tipo merge conflict" test "$(meta "$R" "$ID" '[m["status"], m["base"]["available"], m["kind"]].join(" ")')" = "open true merge conflict"
expect "metadata: percorso in Base64" test "$(meta "$R" "$ID" 'm["path"].unpack1("m0")')" = "memory/a.md"
expect "copia dell'hub con il suo SHA-256" test -f "$R/.git/unison/conflicts/$ID/files/$(printf 'versione hub\n' | sha256sum | cut -c1-64)"
expect "copia del worktree con il suo SHA-256" test -f "$R/.git/unison/conflicts/$ID/files/$(printf 'versione worktree\n' | sha256sum | cut -c1-64)"
expect "voce privata (0700)" test "$(stat -c %a "$R/.git/unison/conflicts/$ID")" = 700
expect "copie private (0600)" test "$(stat -c %a "$R/.git/unison/conflicts/$ID/files/"* | sort -u)" = 600
check "conflicts nel worktree: la voce" 0 "[CONFLICT] .claude/worktrees/feat: memory/a.md (merge conflict)" "$W/feat" conflicts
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
expect "sei copie: hub, due versioni del worktree, base e due candidati" test "$(ls "$R/.git/unison/conflicts/$ID/files" | wc -l)" = 6

section "E. Chiusura automatica"
cp "$R/memory/a.md" "$W/feat/memory/a.md"
check "repliche rese uguali: sync 0" 0 "synchronization complete" "$W/feat" sync
expect "voce resolved con la data" test "$(meta "$R" "$ID" '[m["status"], m["resolved"].to_s.size].join(" ")')" = "resolved 20"
expect "cartella e copie restano" test "$(ls "$R/.git/unison/conflicts/$ID/files" | wc -l)" = 6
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
check "add/add: 10" 10 "memory/n.md (no common base)" "$W/feat" sync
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

section "L. Lotto 5b (ICH-740): merge a tre vie con l'helper della gem installata"
M="$V/f5/merge"; MW="$M/.claude/worktrees"; newrepo "$M"; mkdir -p "$M/memory"
printf '1\n2\n3\n4\n5\n6\n7\n' > "$M/memory/a.md"; echo x > "$M/memory/c.md"
check "init del repository del merge" 0 "Initialized wt" "$M" init
nohook "$M" --detach "$MW/w"
check "sync --all registra w" 0 "[REGISTERED] .claude/worktrees/w" "$M" sync --all
runs() { find "$M/.git/unison/pairs" -mindepth 2 -maxdepth 2 -name 'merge-*' | wc -l; }
unison_files() { find "$M" -name '.unison.*' -not -path '*/.git/*' | wc -l; }
lines() { tr '\n' ' ' < "$1"; }
printf 'H\n2\n3\n4\n5\n6\n7\n' > "$M/memory/a.md"; printf '1\n2\n3\n4\n5\n6\nW\n' > "$MW/w/memory/a.md"
check "T07: righe diverse, merge pulito: 0" 0 "[OK] .claude/worktrees/w: synchronization complete" "$MW/w" sync
expect "T07: il merge nell'hub" test "$(lines "$M/memory/a.md")" = "H 2 3 4 5 6 W "
expect "T07: il merge nel worktree" test "$(lines "$MW/w/memory/a.md")" = "H 2 3 4 5 6 W "
expect "T07: nessuna corsa merge-* e nessun file .unison.* rimasto" test "$(runs)$(unison_files)" = 00
expect "T07: registro vuoto" test -z "$(ids "$M")"
echo hub-c > "$M/memory/c.md"; echo wt-c > "$MW/w/memory/c.md"
check "stessa riga: 10 merge conflict con id" 10 "[CONFLICT] .claude/worktrees/w: memory/c.md (merge conflict)" "$MW/w" sync
IDC=$(idline)
CAND="$M/.git/unison/conflicts/$IDC/files/$(meta "$M" "$IDC" 'm["snapshots"][-1]["candidate"]["sha256"]')"
expect "conflitto: base disponibile" test "$(meta "$M" "$IDC" 'm["base"]["available"]')" = true
expect "conflitto: candidato con i marcatori hub, base e worktree" bash -c "grep -qx '<<<<<<< hub' '$CAND' && grep -qx '||||||| base' '$CAND' && grep -qx '>>>>>>> worktree' '$CAND'"
expect "conflitto: originali intatti" test "$(cat "$M/memory/c.md")-$(cat "$MW/w/memory/c.md")" = hub-c-wt-c
echo wt-c > "$M/memory/c.md"; check "conflitto risolto a mano: 0" 0 "" "$MW/w" sync
echo h > "$M/memory/n.md"; echo w > "$MW/w/memory/n.md"
check "add/add: 10 no common base" 10 "memory/n.md (no common base)" "$MW/w" sync
expect "add/add: base non disponibile" test "$(meta "$M" "$(idline)" 'm["base"]["available"]')" = false
rm "$M/memory/n.md" "$MW/w/memory/n.md"; check "chiude n" 0 "" "$MW/w" sync
printf 'a\0b' > "$M/memory/bin.dat"; check "sync del binario" 0 "" "$MW/w" sync
printf 'h\0b' > "$M/memory/bin.dat"; printf 'a\0w' > "$MW/w/memory/bin.dat"
check "T25: binario cambiato sui due lati: 10 not a text file" 10 "memory/bin.dat (not a text file)" "$MW/w" sync
expect "T25: repliche intatte" test "$(od -An -c "$M/memory/bin.dat" | tr -d ' ')-$(od -An -c "$MW/w/memory/bin.dat" | tr -d ' ')" = 'h\0b-a\0w'
cp "$M/memory/bin.dat" "$MW/w/memory/bin.dat"; check "chiude il binario" 0 "" "$MW/w" sync
printf '[\n1,\n\n\n2\n]\n' > "$M/memory/c.json"; printf 'a:\n\n\nb: 2\n' > "$M/memory/c.yml"; check "sync di c.json e c.yml" 0 "" "$MW/w" sync
printf '[\n1\n\n\n]\n' > "$M/memory/c.json"; printf '[\n1,\n\n9,\n\n2\n]\n' > "$MW/w/memory/c.json"
printf 'a: 1\n\n\nb: 2\n' > "$M/memory/c.yml"; printf 'a:\n\n  x: 1\n\nb: 2\n' > "$MW/w/memory/c.yml"
check "T33: JSON reso non valido dal merge: 10" 10 "memory/c.json (invalid JSON after merge)" "$MW/w" sync
expect "T33: YAML reso non valido dal merge" grep -qF "memory/c.yml (invalid YAML after merge)" "$V/out"
expect "T33: originali intatti" test "$(cat "$M/memory/c.json")|$(cat "$MW/w/memory/c.yml")" = "$(printf '[\n1\n\n\n]')|$(printf 'a:\n\n  x: 1\n\nb: 2')"
cp "$M/memory/c.json" "$MW/w/memory/c.json"; cp "$M/memory/c.yml" "$MW/w/memory/c.yml"; check "chiude json e yml" 0 "" "$MW/w" sync
KEYS=(NEWS.md CURRENT1.md 'a NEW;touch INJECTED;.md' xPATHx.md "$(printf 'n\xe9w.md')")
for n in "${KEYS[@]}"; do printf '1\n2\n3\n' > "$M/memory/$n"; done; check "sync dei nomi con parole chiave" 0 "" "$MW/w" sync
for n in "${KEYS[@]}"; do printf 'H\n2\n3\n' > "$M/memory/$n"; printf '1\n2\nW\n' > "$MW/w/memory/$n"; done
check "nomi con NEW, PATH, CURRENT1, ';' e non UTF-8: merge pulito, 0" 0 "synchronization complete" "$MW/w" sync
expect "nomi con parole chiave: il merge in tutte e due le repliche" bash -c 'for r in "$1" "$2"; do for n in "${@:3}"; do test "$(tr "\n" " " < "$r/memory/$n")" = "H 2 W " || exit 1; done; done' _ "$M" "$MW/w" "${KEYS[@]}"
expect "nessun comando eseguito dal nome (nessun file INJECTED)" test -z "$(find "$V" -name INJECTED)"
printf 'H2\n2\nW\n' > "$M/memory/NEWS.md"; printf 'H\n2\nW2\n' > "$MW/w/memory/NEWS.md"
check "dry-run: merge in attesa, 0" 0 "[PENDING] .claude/worktrees/w: merge memory/NEWS.md" "$MW/w" sync --dry-run
expect "dry-run: nessuna corsa merge-*, repliche invariate" test "$(runs)-$(lines "$M/memory/NEWS.md")" = "0-H2 2 W "
check "status: merge in attesa, 0" 0 "[PENDING] .claude/worktrees/w: merge memory/NEWS.md" "$M" status
check "sync dopo la simulazione: merge pulito" 0 "" "$MW/w" sync
expect "il merge di NEWS.md" test "$(lines "$MW/w/memory/NEWS.md")" = "H2 2 W2 "
check "help: elenco dei comandi" 0 "Commands:" "$V/cwd" help
expect "help non elenca merge-helper" bash -c "! grep -q merge-helper '$V/out'"
check "merge-helper senza argomenti: 64" 64 "usage: wt merge-helper <path>" "$M" merge-helper
check "merge-helper fuori da una sync: 20" 20 "wt merge-helper runs only inside wt sync" "$M" merge-helper memory/a.md
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nauto_merge_text: false\n' > "$M/.git/unison/config.yml"
printf 'X\n2\n3\n4\n5\n6\nW\n' > "$M/memory/a.md"; printf 'H\n2\n3\n4\n5\n6\nY\n' > "$MW/w/memory/a.md"
check "auto_merge_text false: 10 contents changed on both sides" 10 "memory/a.md (contents changed on both sides)" "$MW/w" sync
check "auto_merge_text false: la simulazione dice conflitto (10)" 10 "[CONFLICT] .claude/worktrees/w: memory/a.md (contents changed on both sides)" "$MW/w" sync --dry-run
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\n' > "$M/.git/unison/config.yml"
check "auto_merge_text di nuovo true: merge pulito e voce chiusa" 0 "" "$MW/w" sync
expect "il merge dopo il ritorno a true" test "$(lines "$M/memory/a.md")" = "X 2 3 4 5 6 Y "
printf '1\n2\n3\n4\n' > "$M/memory/p.md"; chmod 644 "$M/memory/p.md"; check "sync di p.md" 0 "" "$MW/w" sync
printf 'H\n2\n3\n4\n' > "$M/memory/p.md"; printf '1\n2\n3\nW\n' > "$MW/w/memory/p.md"; chmod 600 "$MW/w/memory/p.md"
check "contenuto sui due lati e chmod nel worktree: 0" 0 "synchronization complete" "$MW/w" sync
expect "permessi del worktree arrivati nell'hub (0600 sui due lati)" test "$(stat -c %a "$M/memory/p.md")-$(stat -c %a "$MW/w/memory/p.md")" = 600-600
G2="$V/f5/gem è dir"
env GEM_HOME="$G2/gh" GEM_PATH="$G2/gh" "$RB/gem" install -q --local --no-document --install-dir "$G2/gh" --bindir "$G2/bin" "$V/wt-sync.gem" >/dev/null 2>&1
printf 'G\n2\n3\nW\n' > "$M/memory/p.md"; printf 'H\n2\n3\nZ\n' > "$MW/w/memory/p.md"
run "gem in un percorso con spazio e lettere accentate: merge pulito" 0 "synchronization complete" "$MW/w" env GEM_HOME="$G2/gh" GEM_PATH="$G2/gh" PATH="$G2/bin:$RB:/usr/bin" wt sync
expect "gem con spazio: il merge" test "$(lines "$M/memory/p.md")" = "G 2 3 Z "
for i in $(seq -w 1 40); do printf '1\n2\n3\n4\n5\n' > "$M/memory/q$i.md"; done; check "sync di 40 file" 0 "" "$MW/w" sync
for i in $(seq -w 1 40); do printf 'H\n2\n3\n4\n5\n' > "$M/memory/q$i.md"; printf '1\n2\n3\n4\nW\n' > "$MW/w/memory/q$i.md"; done
cat > "$V/f5/ctrlc.sh" <<EOF
cd "$MW/w" && env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt sync >/dev/null 2>"$V/f5/ctrlc.err"; echo "exit=\$?" > "$V/f5/ctrlc.code"
EOF
tmux -L wtverify new-session -d -s s -x 200 -y 30 "bash '$V/f5/ctrlc.sh'"; sleep 1.5
tmux -L wtverify send-keys -t s C-c
for _ in $(seq 1 300); do [ -s "$V/f5/ctrlc.code" ] && break; sleep 0.1; done; tmux -L wtverify kill-server 2>/dev/null
N=$((N + 1)); if [ "$(cat "$V/f5/ctrlc.code")" = exit=130 ] && [ "$(cat "$V/f5/ctrlc.err")" = "wt: interrupted" ]; then OKN=$((OKN + 1)); echo "ok  Ctrl-C durante i merge: una riga wt: interrupted, exit=130"; else echo "KO  Ctrl-C durante i merge: $(cat "$V/f5/ctrlc.code" 2>/dev/null)"; sed 's/^/    err| /' "$V/f5/ctrlc.err" | head -8; fi
expect "Ctrl-C a metà: non tutti i 40 merge sono già fatti" test "$(grep -lx W "$M"/memory/q*.md | wc -l)" -lt 40
check "dopo Ctrl-C la sync riprende e unisce tutto" 0 "synchronization complete" "$MW/w" sync
expect "dopo Ctrl-C: 40 merge in tutte e due le repliche" test "$(cat "$M"/memory/q*.md "$MW"/w/memory/q*.md | grep -c '^W$')" = 80
expect "dopo Ctrl-C: nessun file .unison.* e nessuna corsa" test "$(runs)$(unison_files)" = 00

section "M. Lotto 5b (ICH-741): residui di un merge interrotto"
nohook "$M" --detach "$MW/v"
check "registra v" 0 "[REGISTERED] .claude/worktrees/v" "$M" sync --all
echo resto > "$M/memory/.unison.merge1-a.md"; echo r2 > "$M/.unison.merge1-CLAUDE.md"; echo keep > "$M/.unison.mergeX-CLAUDE.md"
check "status: residui elencati, 0" 0 "[LEFTOVER] $REAL/f5/merge: memory/.unison.merge1-a.md; wt sync moves it" "$M" status
expect "status: nessun create per i residui" bash -c "! grep -q 'create memory/.unison' '$V/out'"
expect "status: niente spostato" test -f "$M/memory/.unison.merge1-a.md"
check "sync --dry-run: residuo elencato, 0" 0 "[LEFTOVER] $REAL/f5/merge: .unison.merge1-CLAUDE.md; wt sync moves it" "$M" sync --all --dry-run
check "sync --all: residuo spostato, 0" 0 "[LEFTOVER] $REAL/f5/merge: memory/.unison.merge1-a.md moved to $REAL/f5/merge/.git/unison/state/merge-leftovers/" "$M" sync --all
expect "fratello di CLAUDE.md spostato" grep -qF "[LEFTOVER] $REAL/f5/merge: .unison.merge1-CLAUDE.md moved to" "$V/out"
expect "nome non esatto accanto a CLAUDE.md resta" test -f "$M/.unison.mergeX-CLAUDE.md"
expect "nessun residuo nei worktree" test -z "$(find "$MW" -name '.unison.merge*')"
LO=$(find "$M/.git/unison/state/merge-leftovers" -mindepth 1 -maxdepth 1 | head -1)
expect "cartella del residuo: file e metadata.json" test "$(LC_ALL=C ls "$LO" | tr '\n' ' ')" = "file metadata.json "
expect "permessi privati: cartella 0700, file 0600" test "$(stat -c %a "$LO")-$(stat -c %a "$LO/file")-$(stat -c %a "$LO/metadata.json")" = 700-600-600
expect "metadata: root e percorso in Base64" "$RB/ruby" -rjson -e 'm = JSON.parse(File.read(ARGV[0] + "/metadata.json")); exit((m["version"] == 1 && m["root"].unpack1("m0").end_with?("/f5/merge") && m["path"].unpack1("m0").include?(".unison.merge1-")) ? 0 : 1)' "$LO"
echo again > "$MW/w/memory/.unison.merge2-a.md"
check "residuo nel worktree, sync --json: leftovers con moved_to" 0 '"moved_to":"' "$MW/w" sync --json
expect "residuo del worktree spostato, non propagato" test ! -e "$MW/w/memory/.unison.merge2-a.md" -a ! -e "$M/memory/.unison.merge2-a.md"
echo q > "$M/memory/.unison.mergenew1-a.md"
check "sync --quiet: nessuna riga [LEFTOVER]" 0 "" "$MW/w" sync --quiet
expect "--quiet: output vuoto" test ! -s "$V/out"
mkdir -p "$M/memory/stuck"; echo s > "$M/memory/stuck/.unison.merge1-s.md"; chmod 555 "$M/memory/stuck"
LOGS=$(stat -c %s "$M"/.git/unison/pairs/*/unison.log | tr '\n' ' ')
check "residuo non spostabile: 20 con il percorso" 20 "cannot move the leftover of an interrupted merge $REAL/f5/merge/memory/stuck/.unison.merge1-s.md" "$MW/w" sync
expect "residuo non spostabile: Unison non avviato" test "$LOGS" = "$(stat -c %s "$M"/.git/unison/pairs/*/unison.log | tr '\n' ' ')"
expect "residuo non spostabile: non propagato" test ! -e "$MW/w/memory/stuck"
expect "residuo non spostabile: nessuna cartella senza file in merge-leftovers" bash -c 'for d in "$1"/*/; do test -e "$d/file" || exit 1; done' _ "$M/.git/unison/state/merge-leftovers"
chmod 755 "$M/memory/stuck"
check "permessi ripristinati: spostato" 0 "memory/stuck/.unison.merge1-s.md moved to" "$MW/w" sync
echo r > "$M/memory/.unison.merge1-a.md"
check "wt remove: il residuo dell'hub va via prima della rimozione" 0 "[LEFTOVER] $REAL/f5/merge: memory/.unison.merge1-a.md moved to" "$M" remove "$MW/v"
expect "wt remove: worktree rimosso" grep -qF "[REMOVED] .claude/worktrees/v" "$V/out"

section "N. T26: kill -9 di Unison durante un merge, sulla gem installata"
nohook "$M" --detach "$MW/v2"; check "registra v2" 0 "[REGISTERED] .claude/worktrees/v2" "$M" sync --all
for i in $(seq -w 1 30); do printf '1\n2\n3\n4\n5\n' > "$M/memory/k$i.md"; done; check "sync dei 30 file k" 0 "" "$M" sync --all
for i in $(seq -w 1 30); do printf 'H\n2\n3\n4\n5\n' > "$M/memory/k$i.md"; printf '1\n2\n3\n4\nW\n' > "$MW/w/memory/k$i.md"; done
( cd "$MW/w" && exec env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt sync ) >"$V/f5/t26.out" 2>"$V/f5/t26.err" &
WTPID=$!; UPID=""
for _ in $(seq 1 3000); do
  if compgen -G "$M/memory/.unison.merge1-k*" >/dev/null; then
    UPID=$(pgrep -f "^unison $REAL/f5/merge/ $REAL/f5/merge/.claude/worktrees/w/" | head -1)
    if [ -n "$UPID" ]; then
      kill -STOP "$UPID" 2>/dev/null
      compgen -G "$M/memory/.unison.merge1-k*" >/dev/null && break
      kill -CONT "$UPID" 2>/dev/null; UPID=""
    fi
  fi
  sleep 0.005
done
expect "T26: Unison fermato con i file del merge nell'hub" test -n "$UPID"
kill -KILL "$UPID" 2>/dev/null; wait "$WTPID"; T26=$?
for _ in $(seq 1 200); do pgrep -f "exe/wt merge-helper memory/k" >/dev/null || break; sleep 0.05; done
expect "T26: wt esce con 20" test "$T26" = 20
expect "T26: Unison was killed by a signal" grep -qF "Unison was killed by a signal" "$V/f5/t26.out"
expect "T26: nessuna corsa merge-* lasciata" test "$(runs)" = 0
expect "T26: residui nell'hub" test "$(find "$M/memory" -maxdepth 1 -name '.unison.merge*' | wc -l)" -ge 2
expect "T26: nessun residuo nei worktree" test -z "$(find "$MW" -name '.unison.merge*')"
expect "T26: originali intatti (versione propria o merge)" bash -c 'for f in "$1"/memory/k*.md "$2"/memory/k*.md; do c=$(tr "\n" " " < "$f"); case "$c" in "H 2 3 4 5 "|"1 2 3 4 W "|"H 2 3 4 W ") ;; *) exit 1;; esac; done' _ "$M" "$MW/w"
check "T26: la sync di v2 sposta i residui dell'hub" 0 "[LEFTOVER] $REAL/f5/merge: memory/.unison.merge1-k" "$MW/v2" sync
expect "T26: nessun residuo nell'hub né in v2" test -z "$(find "$M/memory" "$MW/v2" -name '.unison.merge*')"
check "T26: w resta in recovery: 20 senza Unison" 20 "recovery needed" "$MW/w" sync
check "T26: wt attach w: unione senza base" 10 "(no common base)" "$MW/w" attach "$MW/w"
expect "T26: attach senza residui nel worktree" test -z "$(find "$MW/w" -name '.unison.merge*')"

section "O. Lotto 5b, ambiente ostile"
OU="$(printf 'o\xe9.md')"
printf '1\n2\n3\n' > "$M/memory/$OU"; check "sync del file non UTF-8 per v2" 0 "" "$MW/v2" sync
printf 'uno\n2\n3\n' > "$M/memory/$OU"; printf '1\n2\ntre\n' > "$MW/v2/memory/$OU"
run "merge con GIT_DIR ereditata di un altro worktree" 0 "synchronization complete" "$MW/v2" env GIT_DIR="$M/.git" wt sync
expect "GIT_DIR: il merge del nome non UTF-8" test "$(lines "$M/memory/$OU")" = "uno 2 tre "
echo x > "$M/memory/$(printf '.unison.merge1-caf\xe9.md')"
check "residuo non UTF-8 nel JSON: U+FFFD" 0 'memory/.unison.merge1-caf�.md' "$MW/v2" sync --json
echo y > "$M/memory/$(printf '.unison.merge2-caf\xe9.md')"
check "residuo con un nome non UTF-8 nel testo: i byte restano" 0 "$(printf 'memory/.unison.merge2-caf\xe9.md') moved to" "$MW/v2" sync
run "sync da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone && cd gone && rmdir ../gone && exec wt sync'

section "Z. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

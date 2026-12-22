#!/usr/bin/env bash
# Verify of the phase 3 batches on the installed gem. Batch 3a (PR #3, ICH-705 + ICH-706): the Unison
# adapter and the pair generations had no command yet, so a program loads the installed gem with
# `require "wt"` and drives Wt::Pairs; the overlapping paths go through wt init. Batch 3b (PR #4,
# ICH-707 + ICH-708): groups L-S run wt sync from the command line. Batch 3c (PR #5, ICH-709 +
# ICH-724): group T runs wt status, group U the simulation on a copy of the archives and the paths
# with a line break.
# Usage: fase3.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 5 of .claude/skills/verify/SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
VERSION=$("$RB/ruby" -r "$(realpath "$(dirname "$0")/../../lib/wt/version.rb")" -e 'print Wt::VERSION')   # of this checkout: the gem under test
mkdir -p "$V/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0

wtenv() { env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" "$@"; }
ko() { echo "KO  $1"; sed "s|$REAL/||g; s/^/    out| /" "$V/out" | head -10; sed "s|$REAL/||g; s/^/    err| /" "$V/err" | head -10; }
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
# drive <label> <exit> <needle> <action> <main worktree> <worktree>: the gem as a library.
drive() { local label=$1 want=$2 needle=$3; shift 3; run "$label" "$want" "$needle" "$V/cwd" ruby "$V/driver.rb" "$@"; }
expect() { local label=$1; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then OKN=$((OKN + 1)); echo "ok  $label"; else echo "KO  $label"; fi; }
newrepo() { git init -q -b master "$1"; git -C "$1" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init; }
section() { echo; echo "=== $*"; }
archives() { find "$1" -maxdepth 1 -name 'ar*' -type f | wc -l; }

# The program that wt sync will be: the encoding of exe/wt, the lock, the registry, Unison, the
# result as JSON and Wt::Error as "wt: <message>" with its exit code.
cat > "$V/driver.rb" <<'RUBY'
require "json"
require "wt"
Encoding.default_external = Encoding::UTF_8
action, main, tree = ARGV
begin
  repository = Wt::Repository.discover(main)
  pairs = Wt::Pairs.new(repository)
  config = Wt::Config.load(repository.config_path)
  Wt::Lock.hold(repository.lock_path, timeout: config.lock_timeout_seconds) do
    case action
    when "source" then puts Wt::Pairs.instance_method(:register).source_location.first
    when "register" then puts pairs.register(tree).id
    when "find" then puts(pairs.find(tree)&.id || "none")
    when "sync", "simulate"
      pair = pairs.find(tree)
      abort "wt: not registered" unless pair
      r = pairs.synchronize(pair, paths: config.paths, simulate: action == "simulate")
      scrub = ->(s) { s.dup.force_encoding("UTF-8").scrub }
      puts JSON.generate(status: r.status, success: r.success?, complete: r.complete, aborted: r.aborted,
                         indeterminate: r.indeterminate, skipped: r.skipped.map { |p, why| "#{scrub[p]} (#{why})" },
                         failed: r.failed.map { |p, _| scrub[p] })
    end
  end
rescue Wt::Error => e
  warn "wt: #{e.message}"
  exit e.exit_code
end
RUBY

UNISON_BEFORE=$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)

section "A. la gem contiene il motore e lo carica da sola"
expect "la gem contiene lib/wt/unison.rb e lib/wt/pairs.rb" bash -c "tar -xOf '$V/wt-sync.gem' metadata.gz | gunzip | grep -q 'lib/wt/unison.rb' && tar -xOf '$V/wt-sync.gem' metadata.gz | gunzip | grep -q 'lib/wt/pairs.rb'"
R="$V/f3/repo"; mkdir -p "$V/f3"; newrepo "$R"; mkdir -p "$R/memory/sub"; echo "# hub" > "$R/CLAUDE.md"; echo n > "$R/memory/n.md"; echo s > "$R/memory/sub/s.md"
check "wt init" 0 "Initialized wt in $REAL/f3/repo/.git/unison" "$R" init
drive "require \"wt\" carica la gem installata, non il worktree" 0 "/gh/gems/wt-sync-$VERSION/lib/wt/pairs.rb" source "$R" "$R"

section "B. percorsi sovrapposti (E19, decisione dell'utente)"
printf 'version: 1\npaths:\n  - memory/sub\n  - CLAUDE.md\n  - memory\n' > "$R/.git/unison/config.yml"
check "init riduce memory/sub e memory a memory" 0 "Shared paths: CLAUDE.md, memory" "$R" init
expect "info/exclude senza /memory/sub" bash -c "! grep -q '^/memory/sub$' '$R/.git/info/exclude' && grep -q '^/memory$' '$R/.git/info/exclude'"
check "doctor mostra i percorsi ridotti" 0 "ok       config: shared paths: CLAUDE.md, memory" "$R" doctor
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory\n  - ../x\n  - ../x/y\n' > "$R/.git/unison/config.yml"
check "un percorso rifiutato non assorbe quelli sotto" 20 "../x/y: has a '..' segment" "$R" init
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory\n' > "$R/.git/unison/config.yml"

section "C. registrazione, marcatore e prima sincronizzazione"
git -C "$R" -c core.hooksPath=/dev/null worktree add -q -b feature "$R/.claude/worktrees/feature"; F="$R/.claude/worktrees/feature"; FG="$R/.git/worktrees/feature"
drive "find prima della registrazione" 0 "none" find "$R" "$F"
drive "register" 0 "" register "$R" "$F"; ID=$(cat "$V/out")
expect "id di 16 cifre esadecimali" bash -c "[[ '$ID' =~ ^[0-9a-f]{16}$ ]]"
expect "marcatore nella directory Git privata, 600" test "$(cat "$FG/wt-pair-id")-$(stat -c %a "$FG/wt-pair-id")" = "$ID-600"
expect "pairs/<id> e backup 700, pairs.json 600" test "$(stat -c %a "$R/.git/unison/pairs/$ID" "$R/.git/unison/pairs/$ID/backup" "$R/.git/unison/state/pairs.json" | tr '\n' ' ')" = "700 700 600 "
expect "git status del worktree pulito (marcatore invisibile)" test -z "$(git -C "$F" status --short)"
drive "find dopo la registrazione" 0 "$ID" find "$R" "$F"
drive "prima sincronizzazione" 0 '"status":0,"success":true' sync "$R" "$F"
expect "il worktree riceve CLAUDE.md e memory/sub" test "$(cat "$F/CLAUDE.md" "$F/memory/sub/s.md" | tr '\n' ' ')" = "# hub s "
expect "due archivi ar* nella coppia" test "$(archives "$R/.git/unison/pairs/$ID")" = 2
expect "unison.log nella coppia" test -s "$R/.git/unison/pairs/$ID/unison.log"
expect "impronta degli archivi nel registro" "$RB/ruby" -rjson -e 'a = JSON.parse(File.read(ARGV[0]))["pairs"][0]["archives"]; exit(a.is_a?(Hash) && a.size == 2 ? 0 : 1)' "$R/.git/unison/state/pairs.json"
drive "seconda sincronizzazione senza cambi" 0 '"status":0,"success":true' sync "$R" "$F"

section "D. propagazione nei due sensi"
echo w > "$F/memory/from-tree.md"; echo "# hub 2" > "$R/CLAUDE.md"; rm "$F/memory/n.md"
drive "modifica, aggiunta e cancellazione" 0 '"success":true' sync "$R" "$F"
expect "aggiunta del worktree nell'hub" test "$(cat "$R/memory/from-tree.md")" = w
expect "modifica dell'hub nel worktree" test "$(cat "$F/CLAUDE.md")" = "# hub 2"
expect "cancellazione del worktree nell'hub" test ! -e "$R/memory/n.md"
expect "git status pulito in tutti e due" test -z "$(git -C "$R" status --short --untracked-files=all | grep -v '^?? .claude/')$(git -C "$F" status --short)"

section "E. conflitto e simulazione"
echo hub > "$R/memory/sub/s.md"; echo tree > "$F/memory/sub/s.md"
drive "conflitto: codice Unison 1, percorso saltato" 0 '"status":1,"success":false' sync "$R" "$F"
expect "motivo del conflitto" grep -qF 'memory/sub/s.md (contents changed on both sides)' "$V/out"
expect "originali intatti" test "$(cat "$R/memory/sub/s.md")-$(cat "$F/memory/sub/s.md")" = hub-tree
echo tree > "$F/memory/sub/s.md"; echo hub > "$R/memory/sub/s.md"; cp "$R/memory/sub/s.md" "$F/memory/sub/s.md"
drive "conflitto risolto a mano: modifiche identiche" 0 '"success":true' sync "$R" "$F"
echo pending > "$R/CLAUDE.md"; echo new > "$F/memory/new.md"
before=$(find "$R/CLAUDE.md" "$R/memory" "$F/CLAUDE.md" "$F/memory" -type f -exec sha256sum {} + | sort)
drive "simulazione: cambi in attesa elencati" 0 'would update a file' simulate "$R" "$F"
expect "simulazione: file nuovo elencato" grep -qF 'memory/new.md (would create a file' "$V/out"
expect "simulazione: repliche invariate" test "$before" = "$(find "$R/CLAUDE.md" "$R/memory" "$F/CLAUDE.md" "$F/memory" -type f -exec sha256sum {} + | sort)"
drive "sincronizzazione dopo la simulazione (archivi riscritti, impronta aggiornata)" 0 '"success":true' sync "$R" "$F"
expect "i cambi simulati arrivano" test "$(cat "$F/CLAUDE.md")-$(cat "$R/memory/new.md")" = pending-new

section "F. T19: archivi mancanti o corrotti (E20, E21)"
P="$R/.git/unison/pairs/$ID"; mkdir -p "$V/f3/save"; cp -p "$P"/ar* "$V/f3/save/"
echo gone > "$R/memory/gone.md"; drive "file da cancellare" 0 '"success":true' sync "$R" "$F"; cp -p "$P"/ar* "$V/f3/save/"
rm "$F/memory/gone.md"; rm "$P"/ar*
snap=$(find "$R/memory" "$F/memory" -type f | sort | tr '\n' ' ')
drive "archivi spariti: recovery, codice 20" 20 "recovery needed, nothing was synchronized" sync "$R" "$F"
expect "Unison non è partito: gone.md non torna" test "$snap" = "$(find "$R/memory" "$F/memory" -type f | sort | tr '\n' ' ')"
cp -p "$V/f3/save"/ar* "$P/"; head -c 40 /dev/urandom > "$(ls "$P"/ar* | head -1)"
drive "archivio corrotto: recovery, codice 20" 20 "recovery needed" sync "$R" "$F"
: > "$(ls "$P"/ar* | head -1)"
drive "archivio vuoto: recovery, codice 20" 20 "recovery needed" sync "$R" "$F"
cp -p "$V/f3/save"/ar* "$P/"
drive "archivi rimessi: la cancellazione arriva all'hub" 0 '"success":true' sync "$R" "$F"
expect "gone.md cancellato nell'hub" test ! -e "$R/memory/gone.md"

section "G. confirmbigdel (codice 3) non blocca la coppia"
mv "$F/memory" "$V/f3/memory-bak"; mkdir "$F/memory"
drive "memory svuotata nel worktree: Unison si ferma" 0 '"status":3' sync "$R" "$F"
expect "aborted nel risultato e hub intatto" bash -c "grep -qF '\"aborted\":true' '$V/out' && test -e '$R/memory/from-tree.md'"
rmdir "$F/memory"; mv "$V/f3/memory-bak" "$F/memory"
drive "dopo il blocco la coppia sincronizza" 0 '"success":true' sync "$R" "$F"

section "H. generazione nuova sullo stesso percorso (E6c, T20 di base)"
git -C "$R" worktree remove --force "$F"
expect "git worktree remove cancella il marcatore" test ! -e "$FG/wt-pair-id"
git -C "$R" -c core.hooksPath=/dev/null worktree add -q --detach "$F"; mkdir -p "$F/memory"; echo only > "$F/memory/only.md"; echo "# other" > "$F/CLAUDE.md"
drive "il worktree ricreato non è l'istanza registrata" 0 "none" find "$R" "$F"
drive "register: generazione nuova" 0 "" register "$R" "$F"; ID2=$(cat "$V/out")
expect "id nuovo, vecchia directory cancellata (ICH-729)" bash -c "[ '$ID2' != '$ID' ] && [ ! -e '$R/.git/unison/pairs/$ID' ] && [ -d '$R/.git/unison/pairs/$ID2' ]"
drive "prima sincronizzazione della generazione nuova: unione" 0 '"status":1' sync "$R" "$F"
expect "nessuna cancellazione nell'hub" test "$(ls "$R/memory" | sort | tr '\n' ' ')" = "from-tree.md new.md only.md sub "
expect "CLAUDE.md diverso: conflitto, tutti e due intatti" test "$(cat "$R/CLAUDE.md")-$(cat "$F/CLAUDE.md")" = "pending-# other"

section "I. nomi ostili dei worktree, senza locale (E23)"
for name in "spazio finale " $'tab finale\t' $'ritorno\rnel nome' $'caf\xe9' "caffè ñ"; do
  W="$R/.claude/worktrees/$name"; git -C "$R" -c core.hooksPath=/dev/null worktree add -q --detach "$W"
  label=$(printf '%q' "$name")
  drive "register $label" 0 "" register "$R" "$W"
  drive "sync $label" 0 '"status":0' sync "$R" "$W"
  expect "file nel worktree giusto $label" test -s "$W/memory/new.md"
done
# E35 (ICH-724): Unison would lose the archives of a root with a line break at every run.
for name in $'a capo finale\n' $'a capo\nnel nome'; do
  W="$R/.claude/worktrees/$name"; git -C "$R" -c core.hooksPath=/dev/null worktree add -q --detach "$W"
  label=$(printf '%q' "$name")
  drive "register $label" 0 "" register "$R" "$W"
  drive "sync $label: codice 20 prima di Unison" 20 "whose path contains a line break" sync "$R" "$W"
  expect "nessun file nel worktree $label" test ! -e "$W/memory"
done
expect "nessuna cartella creata da Unison con il nome tagliato" bash -c "! test -e '$R/.claude/worktrees/spazio finale' && ! test -e '$R/.claude/worktrees/tab finale' && ! test -e '$R/.claude/worktrees/a capo finale'"

section "J. errori di stato"
chmod 500 "$R/.git/unison/state"
git -C "$R" -c core.hooksPath=/dev/null worktree add -q --detach "$R/.claude/worktrees/ro"
drive "registro non scrivibile: codice 20" 20 "Permission denied" register "$R" "$R/.claude/worktrees/ro"
expect "nessun marcatore senza registro" test ! -e "$R/.git/worktrees/ro/wt-pair-id"
chmod 700 "$R/.git/unison/state"
cp "$R/.git/unison/state/pairs.json" "$V/f3/pairs.json.bak"; echo '{broken' > "$R/.git/unison/state/pairs.json"
drive "registro rotto: codice 20" 20 "invalid registry" find "$R" "$F"
cp "$V/f3/pairs.json.bak" "$R/.git/unison/state/pairs.json"
drive "register del main worktree: codice 20" 20 "the main worktree has no pair" register "$R" "$R"
N2="$V/f3/noinit"; newrepo "$N2"; git -C "$N2" -c core.hooksPath=/dev/null worktree add -q --detach "$N2/wt"; mkdir -p "$N2/.git/unison"; printf 'version: 1\npaths: [memory]\n' > "$N2/.git/unison/config.yml"
drive "register senza wt init: codice 20" 20 "run 'wt init'" register "$N2" "$N2/wt"

# Batch 3b (PR #4, ICH-707 + ICH-708): wt sync on the installed gem, from the command line.
# sums <dir>: one line with the type and the SHA-256 of every shared entry, to compare replicas.
sums() { ( cd "$1" && find CLAUDE.md handoff.md memory -printf '%y %p\n' 2>/dev/null | LC_ALL=C sort | while read -r t p; do if [ "$t" = f ]; then echo "$t $p $(sha256sum < "$p" | cut -c1-16)"; else echo "$t $p"; fi; done ) | tr '\n' ' '; }
same() { local first; first=$(sums "$1"); shift; for d in "$@"; do [ "$(sums "$d")" = "$first" ] || return 1; done; }
json() { "$RB/ruby" -rjson -e "d = JSON.parse(File.read(ARGV[0], encoding: 'UTF-8')); exit(($1) ? 0 : 1)" "$V/out"; }
S="$V/f3/s"; WS="$S/.claude/worktrees"; newrepo "$S"; mkdir -p "$S/memory/sub"; echo "# hub" > "$S/CLAUDE.md"; echo a > "$S/memory/a.md"; echo k > "$S/memory/keep.md"
check "init del repository di sync" 0 "Initialized wt in" "$S" init
git -C "$S" -c core.hooksPath=/dev/null worktree add -q -b fa "$WS/a"; git -C "$S" -c core.hooksPath=/dev/null worktree add -q -b fb "$WS/b"

section "L. wt sync di una coppia (ICH-707)"
gitstate() { for d in "$S" "$WS/a"; do git -C "$d" status --porcelain; git -C "$d" rev-parse HEAD; git -C "$d" rev-parse --abbrev-ref HEAD; done; }
GIT0=$(gitstate)
check "help sync" 0 "Usage: wt sync [--all] [--dry-run] [--json] [--quiet]" "$V/cwd" help sync
check "sync --help" 0 "Show the pending changes without changing any file" "$V/cwd" sync --help
check "help elenca sync" 0 "sync [--all] [--dry-run] [--json] [--quiet]" "$V/cwd" help
check "sync in a: registrazione automatica" 0 "[REGISTERED] .claude/worktrees/a: new pair" "$WS/a" sync
expect "a ha ricevuto le copie dell'hub" same "$S" "$WS/a"
expect "marcatore e voce nel registro" bash -c "test -s '$S/.git/worktrees/a/wt-pair-id' && grep -q \"\$(cat '$S/.git/worktrees/a/wt-pair-id')\" '$S/.git/unison/state/pairs.json'"
expect "b non toccato da sync in a" test ! -e "$WS/b/memory"
check "sync ripetuto: niente da fare" 0 "[OK] .claude/worktrees/a: synchronization complete" "$WS/a" sync
expect "nessuna riga REGISTERED la seconda volta" bash -c "! grep -q REGISTERED '$V/out'"
echo a2 >> "$WS/a/memory/a.md"; mkdir -p "$WS/a/memory/sub/deep"; echo d > "$WS/a/memory/sub/deep/d.md"; rm "$WS/a/memory/keep.md"
check "T04 T05: modifica, aggiunta in sottocartella e cancellazione verso l'hub" 0 "synchronization complete" "$WS/a" sync
expect "hub uguale ad a" same "$S" "$WS/a"
expect "keep.md cancellato nell'hub" test ! -e "$S/memory/keep.md"
echo h >> "$S/CLAUDE.md"
check "T03: modifica nell'hub verso a" 0 "" "$WS/a" sync
expect "a ha la modifica dell'hub" grep -q '^h$' "$WS/a/CLAUDE.md"
expect "results.json: ok, codice 0" bash -c "grep -q '\"outcome\": \"ok\"' '$S/.git/unison/state/results.json'"
expect "T24: stato Git, HEAD e branch di hub e a come prima" test "$(gitstate)" = "$GIT0"

section "M. --dry-run (T38, E30)"
echo m >> "$WS/a/memory/a.md"; echo new > "$WS/a/memory/new.md"; rm "$S/memory/sub/deep/d.md"
BEFORE_A=$(sums "$WS/a"); BEFORE_S=$(sums "$S"); RES=$(sha256sum < "$S/.git/unison/state/results.json")
check "dry-run: modifica" 0 "[PENDING] .claude/worktrees/a: update memory/a.md" "$WS/a" sync --dry-run
expect "dry-run: file nuovo" grep -qF "[PENDING] .claude/worktrees/a: create memory/new.md" "$V/out"
expect "dry-run: cancellazione" grep -qF "[PENDING] .claude/worktrees/a: delete memory/sub/deep/d.md" "$V/out"
expect "dry-run: repliche invariate" test "$(sums "$WS/a")$(sums "$S")" = "$BEFORE_A$BEFORE_S"
expect "dry-run: results.json invariato" test "$(sha256sum < "$S/.git/unison/state/results.json")" = "$RES"
check "dry-run --json" 0 "" "$WS/a" sync --dry-run --json
expect "dry-run --json: tre cambi in attesa, dry_run true" json 'd["dry_run"] == true && d["pairs"][0]["pending"].map { _1["change"] }.sort == %w[create delete update]'
check "il sync dopo propaga gli stessi cambi" 0 "synchronization complete" "$WS/a" sync
expect "hub uguale ad a dopo il dry-run" same "$S" "$WS/a"
check "dry-run senza cambi" 0 "[OK] .claude/worktrees/a: nothing to synchronize" "$WS/a" sync --dry-run

section "N. conflitti senza merge (T08, T09, E30)"
echo hub >> "$S/memory/a.md"; echo tree >> "$WS/a/memory/a.md"; echo other > "$WS/a/memory/other.md"
check "T08: conflitto, codice 10" 10 "[CONFLICT] .claude/worktrees/a: memory/a.md (merge conflict)" "$WS/a" sync
expect "T08: PARTIAL e messaggio su stderr" bash -c "grep -qF '[PARTIAL]' '$V/out' && grep -qF 'wt: unresolved conflict' '$V/err'"
expect "T08: originali intatti" bash -c "tail -1 '$S/memory/a.md' | grep -qx hub && tail -1 '$WS/a/memory/a.md' | grep -qx tree"
expect "T08: l'altro file è passato" test -s "$S/memory/other.md"
expect "results.json: conflict, codice 10" bash -c "grep -q '\"outcome\": \"conflict\"' '$S/.git/unison/state/results.json'"
cp "$WS/a/memory/a.md" "$S/memory/a.md"
check "conflitto risolto a mano: sync ok" 0 "synchronization complete" "$WS/a" sync
rm "$S/memory/other.md"; echo changed >> "$WS/a/memory/other.md"
check "T09: delete/modify, codice 10" 10 "memory/other.md (conflicting updates)" "$WS/a" sync
expect "T09: il file modificato resta, l'hub resta senza" bash -c "test -s '$WS/a/memory/other.md' && test ! -e '$S/memory/other.md'"
cp "$WS/a/memory/other.md" "$S/memory/other.md"; check "delete/modify risolto: ok" 0 "" "$WS/a" sync
rm -r "$S/memory"; mkdir "$S/memory"
check "memory svuotata nell'hub: confirmbigdel, codice 20" 20 "confirmbigdel" "$WS/a" sync
expect "confirmbigdel: a intatto" test -s "$WS/a/memory/a.md"
rmdir "$S/memory"; cp -r "$WS/a/memory" "$S/memory"
check "dopo confirmbigdel la coppia non è bloccata" 0 "synchronization complete" "$WS/a" sync

section "O. worktree non registrati (D14, T34, scelta 2)"
mkdir -p "$WS/b/memory"; echo mine > "$WS/b/memory/mine.md"
check "b con un file solo suo: codice 10" 10 "[UNREGISTERED] .claude/worktrees/b: its shared files differ from the hub: memory/mine.md" "$WS/b" sync
expect "riga action con wt attach" grep -qF "  action: wt attach $REAL/f3/s/.claude/worktrees/b" "$V/out"
expect "b non registrato e intatto" bash -c "test ! -e '$S/.git/worktrees/b/wt-pair-id' && test \"\$(ls '$WS/b/memory')\" = mine.md"
git -C "$S" -c core.hooksPath=/dev/null worktree add -q --detach "$WS/c"; mkdir -p "$WS/c/memory"; cp "$S/memory/a.md" "$WS/c/memory/a.md"
echo hub2 >> "$S/CLAUDE.md"
check "sync nell'hub = --all: c registrato, b segnalato, codice 10" 10 "[REGISTERED] .claude/worktrees/c: new pair" "$S" sync
expect "a e c convergono con l'hub, b intatto" bash -c "grep -q hub2 '$WS/a/CLAUDE.md' && grep -q hub2 '$WS/c/CLAUDE.md' && test ! -e '$WS/b/CLAUDE.md'"
expect "--all: il messaggio di b su stderr" grep -qF "is not registered: run 'wt attach'" "$V/err"
check "dry-run --all con b: codice 10" 10 "[UNREGISTERED]" "$S" sync --all --dry-run
rm "$WS/b/memory/mine.md"
check "b senza file condivisi: registrato da --all, codice 0" 0 "[REGISTERED] .claude/worktrees/b: new pair" "$S" sync --all
expect "a, b, c, hub uguali" same "$S" "$WS/a" "$WS/b" "$WS/c"

section "P. --all e convergenza (ICH-708: T04, T11, max_passes)"
check "--all senza cambi: 0 e riga di convergenza" 0 "All replicas hold the same files after 1 pass" "$WS/b" sync --all
echo fromc > "$WS/c/memory/c.md"; echo froma > "$WS/a/memory/froma.md"
check "T11: il cambio dell'ultimo worktree arriva al primo alla seconda passata" 0 "after 2 passes" "$S" sync
expect "T04: tutti hanno c.md e froma.md" same "$S" "$WS/a" "$WS/b" "$WS/c"
expect "T04: c.md arrivato in a" test -s "$WS/a/memory/c.md"
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - handoff.md\n  - memory\nmax_passes: 1\n' > "$S/.git/unison/config.yml"
echo late > "$WS/c/memory/late.md"
check "max_passes 1: codice 11" 11 "the replicas still differ after 1 passes (max_passes)" "$S" sync
expect "max_passes 1: nessun dato perso" bash -c "test -s '$WS/c/memory/late.md' && test -s '$S/memory/late.md'"
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - handoff.md\n  - memory\n' > "$S/.git/unison/config.yml"
check "di nuovo con 5 passate: converge" 0 "All replicas hold the same files" "$S" sync
check "--json --all" 0 "" "$S" sync --all --json
expect "--json --all: ok, converged, tre coppie nell'ordine di Git" json 'd["ok"] && d["converged"] && d["all"] && d["pairs"].map { File.basename(_1["worktree"]) } == %w[a b c]'
expect "--json: niente su stderr" test ! -s "$V/err"
check "--quiet --all senza problemi" 0 "" "$S" sync --all --quiet
expect "--quiet: stdout e stderr vuoti" test ! -s "$V/out" -a ! -s "$V/err"
echo q1 >> "$S/memory/a.md"; echo q2 >> "$WS/b/memory/a.md"
check "--quiet con un conflitto: solo CONFLICT e PARTIAL" 10 "[CONFLICT] .claude/worktrees/b" "$S" sync --quiet
expect "--quiet: niente OK" bash -c "! grep -q '^\[OK\]' '$V/out'"
expect "conflitto con --all: avviso sugli altri worktree" grep -qF "other worktrees may still have different versions" "$V/err"
cp "$S/memory/a.md" "$WS/b/memory/a.md"; check "conflitto risolto: converge" 0 "" "$S" sync

section "Q. rifiuti prima di ogni scrittura"
git -C "$WS/a" -c user.name=v -c user.email=v@e add -f memory/c.md; git -C "$WS/a" -c user.name=v -c user.email=v@e commit -q -m track
BEFORE=$(sums "$S")$(sums "$WS/b")
check "T17: percorso tracciato nel branch di a" 20 "contains files tracked by Git in $REAL/f3/s/.claude/worktrees/a" "$WS/b" sync --all
expect "T17: repliche invariate" test "$(sums "$S")$(sums "$WS/b")" = "$BEFORE"
git -C "$WS/a" -c user.name=v -c user.email=v@e rm -q --cached memory/c.md; git -C "$WS/a" -c user.name=v -c user.email=v@e commit -q -m untrack
check "dopo il commit che lo toglie: ok" 0 "" "$S" sync
git init -q "$S/memory/tool"
check "repository annidato nell'hub: codice 20" 20 "memory/tool/.git is a Git repository inside a shared path" "$WS/a" sync
expect "repository annidato: niente copiato in a" test ! -e "$WS/a/memory/tool"
rm -rf "$S/memory/tool"; ln -s /etc "$WS/c/handoff.md"
check "link simbolico nel worktree c: codice 20" 20 "is a symbolic link in $REAL/f3/s/.claude/worktrees/c" "$S" sync
rm "$WS/c/handoff.md"
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n' > "$S/.git/unison/config.yml"
flock "$S/.git/unison/sync.lock" sleep 3 & LOCKER=$!; sleep 0.3
check "lock tenuto, timeout 0: codice 11" 11 "another wt process holds the lock" "$WS/a" sync
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 30\n' > "$S/.git/unison/config.yml"
T0=$(date +%s%N); check "lock tenuto, timeout 30: aspetta e riesce" 0 "synchronization complete" "$WS/a" sync; T1=$(date +%s%N)
expect "ha aspettato il lock (più di 1,5 s)" test $(( (T1 - T0) / 1000000 )) -gt 1500
wait $LOCKER
for i in 1 2 3; do ( cd "$S" && wtenv wt sync --all >"$V/race.s$i.out" 2>"$V/race.s$i.err"; echo "exit=$?" >> "$V/race.s$i.out" ) & done; wait
expect "T12: tre sync --all insieme, tutti 0" test "$(cat "$V"/race.s?.out | grep -c '^exit=0$')" = 3
check "sync fuori da Git: codice 20" 20 "not a Git repository" "$V/cwd" sync
N3="$V/f3/noinit3"; newrepo "$N3"
check "sync senza wt init: codice 20" 20 "run 'wt init'" "$N3" sync
check "sync extra: codice 64" 64 "unexpected argument 'extra'" "$WS/a" sync extra
check "sync --bogus: codice 64" 64 "invalid option: --bogus" "$WS/a" sync --bogus
check "sync --dry: nessuna abbreviazione" 64 "invalid option: --dry" "$WS/a" sync --dry
check "sync --all --all: ripetuta, ok" 0 "" "$S" sync --all --all

section "R. ambiente ostile sulla superficie (senza locale)"
H="$V/f3/caf"$'\xe9'" repo ünï"; newrepo "$H"; mkdir -p "$H/memory"; echo é > "$H/memory/é.md"; check "init nel repository ostile" 0 "" "$H" init
git -C "$H" -c core.hooksPath=/dev/null worktree add -q --detach "$H/.claude/worktrees/w"$'\xe9'; git -C "$H" -c core.hooksPath=/dev/null worktree add -q --detach "$H/.claude/worktrees/a capo"$'\n'"nel nome "
check "sync nel worktree con nome non UTF-8" 0 "synchronization complete" "$H/.claude/worktrees/w"$'\xe9' sync
check "sync --all --json con nomi ostili: l'a capo nel nome è un errore della sua coppia (E35)" 20 "" "$H" sync --all --json
expect "JSON valido, U+FFFD al posto del byte non UTF-8, il worktree non UTF-8 sincronizzato" json 'd["pairs"].any? { _1["worktree"].include?("�") && _1["outcome"] == "ok" } && d["pairs"].any? { _1["errors"].any? { |e| e["reason"].include?("contains a line break") } }'
expect "il worktree con l'a capo nel nome non riceve file" test ! -e "$H/.claude/worktrees/a capo"$'\n'"nel nome /memory"
git -C "$H" worktree remove --force "$H/.claude/worktrees/a capo"$'\n'"nel nome "
git -C "$H" -c core.hooksPath=/dev/null worktree add -q --detach "$H/.claude/worktrees/gone"; rm -rf "$H/.claude/worktrees/gone"
check "worktree prunable: SKIPPED, codice 0" 0 "[SKIPPED] .claude/worktrees/gone: missing or prunable worktree" "$H" sync --all
run "GIT_DIR di un altro worktree ereditata: sincronizza c" 0 "[OK] .claude/worktrees/c" "$S/.claude/worktrees/c" env GIT_DIR="$S/.git/worktrees/a" GIT_WORK_TREE="$WS/a" wt sync
expect "la riga parla di c, non di a" bash -c "! grep -q 'worktrees/a' '$V/out'"
mkdir -p "$V/f3/gone"; ( cd "$V/f3/gone" && rmdir "$V/f3/gone" && wtenv wt sync ) >"$V/out" 2>"$V/err"; code=$?
N=$((N + 1)); if [ $code = 20 ] && grep -q "^wt: .*No such file or directory" "$V/err" && ! grep -qE '\.rb:[0-9]+:in ' "$V/err"; then OKN=$((OKN + 1)); echo "ok  directory corrente cancellata: codice 20, una riga"; else ko "directory corrente cancellata: exit=$code"; fi

section "S. Ctrl-C durante wt sync --all in tmux"
# About 5 s of work with 6000 new files and three worktrees: the Ctrl-C lands in the middle.
mkdir -p "$S/memory/bulk"; for i in $(seq 1 6000); do echo "$i" > "$S/memory/bulk/f$i.md"; done
cat > "$V/f3/ctrlc.sh" <<EOF
cd "$S" && env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt sync --all >/dev/null 2>"$V/f3/ctrlc.err"; echo "exit=\$?" > "$V/f3/ctrlc.code"
EOF
tmux -L wtverify new-session -d -s s -x 200 -y 30 "bash '$V/f3/ctrlc.sh'"; sleep 1.5
tmux -L wtverify send-keys -t s C-c
for _ in $(seq 1 300); do [ -s "$V/f3/ctrlc.code" ] && break; sleep 0.1; done; tmux -L wtverify kill-server 2>/dev/null
N=$((N + 1)); if [ "$(cat "$V/f3/ctrlc.code")" = exit=130 ] && [ "$(cat "$V/f3/ctrlc.err")" = "wt: interrupted" ]; then OKN=$((OKN + 1)); echo "ok  Ctrl-C: una riga wt: interrupted, exit=130"; else echo "KO  Ctrl-C: $(cat "$V/f3/ctrlc.code" 2>/dev/null)"; sed 's/^/    err| /' "$V/f3/ctrlc.err" | head -8; fi
expect "Ctrl-C a metà: non tutti i 6000 file sono già arrivati" test "$(ls "$WS/a/memory/bulk" "$WS/b/memory/bulk" "$WS/c/memory/bulk" 2>/dev/null | grep -c '^f')" -lt 18000
check "dopo Ctrl-C la sincronizzazione riprende e converge" 0 "All replicas hold the same files" "$S" sync --all
expect "6000 file in tutti i worktree" test "$(ls "$WS/a/memory/bulk" "$WS/b/memory/bulk" "$WS/c/memory/bulk" | grep -c '^f')" = 18000
expect "results.json leggibile dopo Ctrl-C" "$RB/ruby" -rjson -e "JSON.parse(File.read('$S/.git/unison/state/results.json'))"

section "T. wt status (ICH-709): ultimo risultato, simulazione su una copia, worktree da registrare e mancanti"
# A repository of its own, with a name that is not ASCII: status reads the state of every pair.
T="$V/f3/stato è"; WT="$T/.claude/worktrees"; newrepo "$T"; mkdir -p "$T/memory"; echo a > "$T/memory/a.md"; echo c > "$T/memory/c.md"
check "init del repository di status" 0 "Initialized wt in" "$T" init
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$WT/a"; git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$WT/b"
# Everything under .git/unison but the directory itself, with type, path, size, date, mode and
# content, and the shared files of every replica: a simulation must leave all of it as it is (T22).
tsnap() { ( cd "$T" && { find .git/unison -mindepth 1 -printf '%y %p %s %T@ %m\n'; find memory .claude/worktrees/*/memory -printf '%y %p %s %T@ %m\n'; find .git/unison memory .claude/worktrees/*/memory -type f -exec sha256sum {} +; } | sort ); }
check "status prima della prima sync: worktree da registrare, codice 0" 0 "[PENDING] .claude/worktrees/a: not registered yet; wt sync will register it" "$T" status
expect "status non registra niente (nessun pairs.json, nessun marcatore)" bash -c "test ! -e '$T/.git/unison/state/pairs.json' && test ! -e '$T/.git/worktrees/a/wt-pair-id'"
check "sync --all" 0 "All replicas hold the same files" "$T" sync --all
check "status pulito: codice 0" 0 "[OK] .claude/worktrees/b: nothing to synchronize" "$T" status
expect "riga [LAST] con data UTC ed esito" grep -qE '^\[LAST\] \.claude/worktrees/a: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z ok$' "$V/out"
echo "a, hub" > "$T/memory/a.md"; echo nuovo > "$WT/b/memory/n.md"; rm "$WT/a/memory/c.md"
BEFORE_T=$(tsnap)
check "modifiche in attesa: codice 0, update dall'hub" 0 "[PENDING] .claude/worktrees/a: update memory/a.md" "$T" status
expect "delete dal worktree a" grep -qF "[PENDING] .claude/worktrees/a: delete memory/c.md" "$V/out"
expect "create dal worktree b" grep -qF "[PENDING] .claude/worktrees/b: create memory/n.md" "$V/out"
cp "$V/out" "$V/f3/status1.out"
check "status ripetuto (T22)" 0 "" "$T" status
expect "T22: lo stesso output" cmp -s "$V/out" "$V/f3/status1.out"
expect "T22: .git/unison e repliche invariate (contenuto, date, permessi), nessuna copia in tmp" test "$(tsnap)" = "$BEFORE_T"
check "sync --all propaga i cambi elencati" 0 "All replicas hold the same files" "$T" sync --all
expect "update, delete e create arrivati ovunque" bash -c "test \"\$(cat '$WT/b/memory/a.md')\" = 'a, hub' && test ! -e '$T/memory/c.md' && test -s '$WT/a/memory/n.md'"
echo "hub 2" > "$T/memory/a.md"; echo "worktree a" > "$WT/a/memory/a.md"
# With the merge on, a file changed on both sides is a pending merge (lotto 5b, decisione del 2026-12-15).
check "cambio sui due lati: merge in attesa, codice 0" 0 "[PENDING] .claude/worktrees/a: merge memory/a.md" "$T" status
rm "$WT/a/memory/a.md"
check "conflitto trovato dalla simulazione: codice 10" 10 "[CONFLICT] .claude/worktrees/a: memory/a.md (conflicting updates)" "$T" status
check "sync --all con il conflitto: codice 10" 10 "" "$T" sync --all
echo "hub 2" > "$WT/a/memory/a.md"
check "conflitto risolto a mano, noto solo dall'ultimo risultato: codice 10" 10 "[LAST CONFLICT] .claude/worktrees/a: memory/a.md (conflicting updates)" "$T" status
expect "la simulazione non trova più il conflitto" bash -c "! grep -q '^\[CONFLICT\]' '$V/out'"
expect "messaggio dell'ultimo risultato su stderr" grep -qF "wt: the last synchronization of a pair ended with a conflict" "$V/err"
check "status --quiet: solo il conflitto" 10 "[LAST CONFLICT]" "$T" status --quiet
expect "--quiet senza [OK], [PENDING], [LAST] ok" bash -c "! grep -qE '^\[(OK|PENDING|LAST)\] ' '$V/out'"
check "status --worktree b: il conflitto di a non conta" 0 "[OK] .claude/worktrees/b" "$T" status --worktree "$WT/b"
expect "--worktree b non parla di a" bash -c "! grep -q 'worktrees/a' '$V/out'"
check "--worktree relativo, da un altro worktree" 0 "[LAST] .claude/worktrees/b" "$WT/a" status --worktree ../b
check "status --json con il conflitto: codice 10" 10 "" "$T" status --json
expect "JSON: code 10, last con il conflitto, worktree e pending" json 'd["code"] == 10 && d["pairs"].any? { _1["last"] && _1["last"]["outcome"] == "conflict" } && d["pairs"].all? { _1.key?("pending") && _1.key?("worktree") }'
check "sync --all chiude il conflitto (contenuti uguali)" 0 "All replicas hold the same files" "$T" sync --all
check "status di nuovo 0" 0 "[LAST] .claude/worktrees/a" "$T" status
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$WT/c"; mkdir -p "$WT/c/memory"; echo mio > "$WT/c/memory/mio.md"
check "worktree non registrato con un file proprio: codice 10 e wt attach" 10 "[UNREGISTERED] .claude/worktrees/c: its shared files differ from the hub: memory/mio.md" "$T" status
expect "riga action con il comando" grep -qF "  action: wt attach " "$V/out"
check "--quiet tiene il worktree da registrare" 10 "action: wt attach" "$T" status --quiet
git -C "$T" worktree remove --force "$WT/c"
git -C "$T" worktree remove --force "$WT/b"
check "coppia con il worktree rimosso: [MISSING] con l'ultimo risultato, codice 0" 0 "[MISSING] .claude/worktrees/b: pair " "$T" status
expect "[MISSING] riporta l'ultimo risultato e la cancellazione al prossimo sync" grep -qE '^\[MISSING\] \.claude/worktrees/b: pair [0-9a-f]{16} .*; last result .* ok; the next wt sync deletes it$' "$V/out"
check "--worktree di una coppia mancante: solo [MISSING]" 0 "[MISSING]" "$T" status --worktree "$WT/b"
expect "una riga sola" test "$(wc -l < "$V/out")" = 1
check "--quiet senza nulla da fare: nessuna riga" 0 "" "$T" status --quiet
expect "--quiet: stdout vuoto" test ! -s "$V/out"
check "--worktree sul main worktree: 20" 20 "the main worktree has no pair" "$T" status --worktree "$T"
check "--worktree sconosciuto: 20" 20 "not a linked worktree of" "$T" status --worktree /nonexistent
check "--worktree senza valore: 64" 64 "missing argument: --worktree" "$T" status --worktree
check "--worktree ripetuto: vale l'ultimo" 0 "[LAST] .claude/worktrees/a" "$T" status --worktree /nonexistent --worktree "$WT/a"
check "--worktree abbreviato: 64" 64 "invalid option: --work" "$T" status --work "$WT/a"
check "argomento in più: 64" 64 "unexpected argument 'extra'" "$T" status extra
N5="$V/f3/noinit5"; newrepo "$N5"
check "status --json prima di wt init: documento con 20" 20 "" "$N5" status --json
expect "JSON d'errore con il messaggio di wt init" json '!d["ok"] && d["code"] == 20 && d["message"].include?("run '"'"'wt init'"'"'")'
mkdir -p "$T/.git/unison/tmp/0123456789abcdef"; echo left > "$T/.git/unison/tmp/0123456789abcdef/ar00000000000000000000000000000000"
check "copia lasciata da un kill -9: status la toglie" 0 "" "$T" status
expect "tmp/ non c'è più" test ! -e "$T/.git/unison/tmp"
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n' > "$T/.git/unison/config.yml"
flock "$T/.git/unison/sync.lock" sleep 2 & LOCKER=$!; sleep 0.3
check "lock tenuto da una sync, timeout 0: codice 11" 11 "another wt process holds the lock" "$T" status
check "lock tenuto, --json: documento con 11" 11 "" "$T" status --json
expect "JSON d'errore con code 11" json '!d["ok"] && d["code"] == 11'
wait $LOCKER
printf 'version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 30\n' > "$T/.git/unison/config.yml"
echo "a" > "$WT/a/memory/a.md"
run "GIT_DIR di un altro repository ereditata: status parla del suo" 0 "[PENDING] .claude/worktrees/a: update memory/a.md" "$WT/a" env GIT_DIR="$S/.git" GIT_WORK_TREE="$S" wt status
expect "nessuna riga dell'altro repository" bash -c "! grep -q 'worktrees/c' '$V/out'"
mkdir -p "$T/memory/bulk"; for i in $(seq 1 15000); do echo "$i" > "$T/memory/bulk/f$i.md"; done
cat > "$V/f3/status-ctrlc.sh" <<EOF
cd "$T" && env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt status >/dev/null 2>"$V/f3/status-ctrlc.err"; echo "exit=\$?" > "$V/f3/status-ctrlc.code"
EOF
BEFORE_T=$(tsnap)
tmux -L wtverify new-session -d -s st -x 200 -y 30 "bash '$V/f3/status-ctrlc.sh'"
for _ in $(seq 1 400); do compgen -G "$T/.git/unison/tmp/*/unison.log" >/dev/null && break; sleep 0.01; done
tmux -L wtverify send-keys -t st C-c
for _ in $(seq 1 300); do [ -s "$V/f3/status-ctrlc.code" ] && break; sleep 0.1; done; tmux -L wtverify kill-server 2>/dev/null
N=$((N + 1)); if [ "$(cat "$V/f3/status-ctrlc.code")" = exit=130 ] && [ "$(cat "$V/f3/status-ctrlc.err")" = "wt: interrupted" ]; then OKN=$((OKN + 1)); echo "ok  Ctrl-C durante la simulazione di status: wt: interrupted, exit=130"; else echo "KO  Ctrl-C durante status: $(cat "$V/f3/status-ctrlc.code" 2>/dev/null)"; sed 's/^/    err| /' "$V/f3/status-ctrlc.err" | head -8; fi
expect "dopo Ctrl-C: nessuna copia in tmp, .git/unison e repliche invariate" test "$(tsnap)" = "$BEFORE_T"
rm -rf "$T/memory/bulk"

section "U. --dry-run sulla copia degli archivi (ICH-709) e a capo nel percorso (ICH-724)"
arsums() { find "$T/.git/unison/pairs" -name 'ar*' -type f -printf '%p %T@ ' -exec sha256sum {} \; | sort; }
check "sync --all prima del dry-run" 0 "All replicas hold the same files" "$T" sync --all
echo "dry" > "$T/memory/dry.md"; BEFORE_AR=$(arsums)
check "sync --dry-run: il file nuovo è in attesa" 0 "[PENDING] .claude/worktrees/a: create memory/dry.md" "$T" sync --dry-run
expect "--dry-run: archivi veri invariati (contenuto e data)" test "$(arsums)" = "$BEFORE_AR"
expect "--dry-run: nessuna copia in tmp" test ! -e "$T/.git/unison/tmp"
check "la sync vera dopo il dry-run propaga" 0 "All replicas hold the same files" "$T" sync --all
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$WT/a capo"$'\n'"nel nome"
check "status con un worktree con l'a capo nel nome: errore della sua coppia, 20" 20 "whose path contains a line break" "$T" status
expect "il messaggio scrive l'a capo come \\n" grep -qF 'a capo\nnel nome: wt does not synchronize' "$V/out"
expect "la coppia sana resta nel report" grep -qF "[LAST] .claude/worktrees/a: " "$V/out"
check "status --worktree a: la coppia sana dà 0" 0 "[OK] .claude/worktrees/a" "$T" status --worktree "$WT/a"
expect "il worktree con l'a capo non riceve file" test ! -e "$WT/a capo"$'\n'"nel nome/memory"
git -C "$T" worktree remove --force "$WT/a capo"$'\n'"nel nome"
NL="$V/f3/hub"$'\n'"a capo"; newrepo "$NL"; mkdir -p "$NL/memory"; echo a > "$NL/memory/a.md"
check "init in un hub con l'a capo nel percorso: funziona" 0 "Initialized wt in" "$NL" init
git -C "$NL" -c core.hooksPath=/dev/null worktree add -q --detach "$V/f3/hubnl-tree"
check "sync --all nell'hub con l'a capo: 20 prima di Unison" 20 "whose path contains a line break" "$NL" sync --all
check "status nell'hub con l'a capo: 20 con [ERROR] in testa" 20 "whose path contains a line break" "$NL" status
expect "status: la prima riga è [ERROR]" bash -c "head -1 '$V/out' | grep -q '^\[ERROR\] '"
expect "nessun file nel worktree dell'hub con l'a capo" test ! -e "$V/f3/hubnl-tree/memory"

section "K. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

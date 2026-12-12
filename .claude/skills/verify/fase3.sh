#!/usr/bin/env bash
# Verify of the phase 3 batches on the installed gem. Batch 3a (PR #3, ICH-705 + ICH-706): the Unison
# adapter and the pair generations have no command yet, so a program loads the installed gem with
# `require "wt"`, as `wt sync` will, and drives Wt::Pairs; the overlapping paths go through wt init.
# Usage: fase3.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 5 of SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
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
names() { LC_ALL=C ls -A "$1" | tr '\n' ' '; }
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
drive "require \"wt\" carica la gem installata, non il worktree" 0 "/gh/gems/wt-sync-0.1.0/lib/wt/pairs.rb" source "$R" "$R"

section "B. percorsi sovrapposti (E19, decisione dell'utente)"
printf 'version: 1\npaths:\n  - memory/sub\n  - CLAUDE.md\n  - memory\n' > "$R/.git/unison/config.yml"
check "init riduce memory/sub e memory a memory" 0 "Shared paths: CLAUDE.md, memory" "$R" init
expect "info/exclude senza /memory/sub" bash -c "! grep -q '^/memory/sub$' '$R/.git/info/exclude' && grep -q '^/memory$' '$R/.git/info/exclude'"
check "doctor mostra i percorsi ridotti" 0 "ok       config: shared paths: CLAUDE.md, memory" "$R" doctor
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory\n  - ../x\n  - ../x/y\n' > "$R/.git/unison/config.yml"
check "un percorso rifiutato non assorbe quelli sotto" 20 "../x/y: has a '..' segment" "$R" init
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory\n' > "$R/.git/unison/config.yml"

section "C. registrazione, marcatore e prima sincronizzazione"
git -C "$R" worktree add -q -b feature "$R/.claude/worktrees/feature"; F="$R/.claude/worktrees/feature"; FG="$R/.git/worktrees/feature"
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
git -C "$R" worktree add -q --detach "$F"; mkdir -p "$F/memory"; echo only > "$F/memory/only.md"; echo "# other" > "$F/CLAUDE.md"
drive "il worktree ricreato non è l'istanza registrata" 0 "none" find "$R" "$F"
drive "register: generazione nuova" 0 "" register "$R" "$F"; ID2=$(cat "$V/out")
expect "id nuovo, vecchia directory conservata" bash -c "[ '$ID2' != '$ID' ] && [ -d '$R/.git/unison/pairs/$ID' ] && [ -d '$R/.git/unison/pairs/$ID2' ]"
drive "prima sincronizzazione della generazione nuova: unione" 0 '"status":1' sync "$R" "$F"
expect "nessuna cancellazione nell'hub" test "$(ls "$R/memory" | sort | tr '\n' ' ')" = "from-tree.md new.md only.md sub "
expect "CLAUDE.md diverso: conflitto, tutti e due intatti" test "$(cat "$R/CLAUDE.md")-$(cat "$F/CLAUDE.md")" = "pending-# other"

section "I. nomi ostili dei worktree, senza locale (E23)"
for name in "spazio finale " $'tab finale\t' $'a capo finale\n' $'a capo\nnel nome' $'caf\xe9' "caffè ñ"; do
  W="$R/.claude/worktrees/$name"; git -C "$R" worktree add -q --detach "$W"
  label=$(printf '%q' "$name")
  drive "register $label" 0 "" register "$R" "$W"
  drive "sync $label" 0 '"status":0' sync "$R" "$W"
  expect "file nel worktree giusto $label" test -s "$W/memory/new.md"
done
expect "nessuna cartella creata da Unison con il nome tagliato" bash -c "! test -e '$R/.claude/worktrees/spazio finale' && ! test -e '$R/.claude/worktrees/tab finale' && ! test -e '$R/.claude/worktrees/a capo finale'"

section "J. errori di stato"
chmod 500 "$R/.git/unison/state"
git -C "$R" worktree add -q --detach "$R/.claude/worktrees/ro"
drive "registro non scrivibile: codice 20" 20 "Permission denied" register "$R" "$R/.claude/worktrees/ro"
expect "nessun marcatore senza registro" test ! -e "$R/.git/worktrees/ro/wt-pair-id"
chmod 700 "$R/.git/unison/state"
cp "$R/.git/unison/state/pairs.json" "$V/f3/pairs.json.bak"; echo '{broken' > "$R/.git/unison/state/pairs.json"
drive "registro rotto: codice 20" 20 "invalid registry" find "$R" "$F"
cp "$V/f3/pairs.json.bak" "$R/.git/unison/state/pairs.json"
drive "register del main worktree: codice 20" 20 "the main worktree has no pair" register "$R" "$R"
N2="$V/f3/noinit"; newrepo "$N2"; git -C "$N2" worktree add -q --detach "$N2/wt"; mkdir -p "$N2/.git/unison"; printf 'version: 1\npaths: [memory]\n' > "$N2/.git/unison/config.yml"
drive "register senza wt init: codice 20" 20 "run 'wt init'" register "$N2" "$N2/wt"

section "K. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

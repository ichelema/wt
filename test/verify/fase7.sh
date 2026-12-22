#!/usr/bin/env bash
# Verify of the phase 7 batches on the installed gem. Batch 7a (ICH-800, ICH-801): wt diff (groups A
# to D) and wt log (groups E to H). ICH-814 and ICH-809: the saved versions, wt log <file> and wt
# compact (groups I to L). Batch 7b (ICH-802, ICH-803): wt config, wt tracked, wt track and wt untrack
# (groups M to P).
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
rm "$W/a/memory/a.md"; check "il worktree cancella il file dopo il conflitto: 10" 10 "memory/a.md (conflicting updates)" "$W/a" sync
check "wt diff mostra la cancellazione" 0 "worktree: no file" "$W/a" diff memory/a.md
expect "nessun rimando a un wt sync che non può registrare la base" hasnt "to record the base again"
chmod 000 "$W/a/memory/b.bin"; check "replica illeggibile: 0 con l'avviso" 0 "the file changed in the worktree" "$W/a" diff memory/b.bin; chmod 644 "$W/a/memory/b.bin"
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

section "E. CLI di wt log"
check "help elenca log" 0 "  log " "$V/cwd" help
check "help log: novità e limite" 0 "only when it brought news" "$V/cwd" help log
check "log con due argomenti: 64" 64 "unexpected argument 'b'" "$R" log a b
check "log --json: 64" 64 "invalid option: --json" "$R" log --json
L="$F/log"; LW="$L/.claude/worktrees"; H="$L/.git/unison/state/history.jsonl"
newrepo "$L"; mkdir -p "$L/memory"; printf 'l1\nl2\nl3\nl4\nl5\nl6\n' > "$L/memory/m.md"; echo a > "$L/memory/a.md"
check "log senza wt init: 20" 20 "run 'wt init'" "$L" log
check "init" 0 "Initialized wt" "$L" init
check "storico vuoto: 0" 0 "No synchronizations recorded" "$L" log
count() { grep -c '' "$H"; }

section "F. Quali sincronizzazioni lasciano una voce"
( cd "$L" && wtenv git worktree add -q --detach "$LW/a" ) >"$V/out" 2>"$V/err"
check "git worktree add con l'hook: coppia nuova" 0 ".claude/worktrees/a: new pair, 1 change" "$L" log
sed -i 's/^l1$/hub/' "$L/memory/m.md"; sed -i 's/^l6$/worktree/' "$LW/a/memory/m.md"
check "sync con un merge" 0 "[OK]" "$LW/a" sync
check "il merge ha il nome del file" 0 "  merged: memory/m.md" "$L" log
expect "due voci" test "$(count)" = 2
check "sync senza cambi" 0 "[OK]" "$L" sync --all; check "status" 0 "" "$L" status
echo nuovo > "$L/memory/n.md"; check "sync --dry-run" 0 "[PENDING]" "$L" sync --dry-run
expect "nessuna voce nuova" test "$(count)" = 2
rm "$L/memory/n.md"; echo hub > "$L/memory/a.md"; echo wt > "$LW/a/memory/a.md"
for n in 1 2 3; do check "conflitto, sync $n: 10" 10 "memory/a.md" "$L" sync --all; done
expect "il conflitto ripetuto lascia una voce" test "$(count)" = 3
check "log con un conflitto: 0" 0 "  conflict: memory/a.md (merge conflict) c-" "$LW/a" log
check "resolve --manual" 0 "manual/hub.md" "$LW/a" resolve memory/a.md --manual
check "resolve --root" 0 "[RESOLVED]" "$LW/a" resolve memory/a.md --root
expect "la chiusura lascia una voce" test "$(count)" = 4
echo stop > "$LW/a/memory/s.md"
printf '{"session_id":"v","hook_event_name":"Stop","cwd":"%s","stop_hook_active":false}' "$LW/a" > "$F/stop.json"
run "hook stop: 0" 0 "" "$LW/a" sh -c 'wt hook stop < "$1"' sh "$F/stop.json"
expect "l'hook stop lascia una voce" test "$(count)" = 5
echo ultimo > "$LW/a/memory/u.md"; check "wt remove" 0 "[REMOVED]" "$L" remove "$LW/a"
check "la voce resta dopo wt remove" 0 ".claude/worktrees/a: 1 change" "$L" log
expect "sei voci" test "$(count)" = 6

section "G. Sola lettura, lock, storico rovinato"
P1=$(print "$L/.git/unison"); check "log" 0 "" "$L" log
expect "stato di wt invariato" test "$(print "$L/.git/unison")" = "$P1"
( exec 9>>"$L/.git/unison/sync.lock"; flock 9; sleep 20 ) & LOCKER=$!
sleep 0.5; T0=$(date +%s); check "log con il lock occupato: 0" 0 "[CONFLICT]" "$L" log
expect "log non aspetta il lock" test $(( $(date +%s) - T0 )) -lt 10
pkill -P "$LOCKER" sleep; wait "$LOCKER" 2>/dev/null
printf '{"version":1,"ti' >> "$H"
check "riga troncata: 20 con le altre voci" 20 "history.jsonl:7: not a valid entry" "$L" log
expect "le altre voci ci sono" has "merged: memory/m.md"
nohook "$L" --detach "$LW/b"; check "sync con la riga troncata: 0" 0 "[REGISTERED]" "$L" sync --all
check "la voce nuova la toglie: 0" 0 ".claude/worktrees/b: new pair" "$L" log
"$RB/ruby" -e 'l = File.readlines(ARGV[0]); File.write(ARGV[0], (l * 200).first(1100).join)' "$H"
echo limite > "$L/memory/limite.md"; check "sync oltre il limite" 0 "[OK]" "$L" sync --all
expect "restano 1000 righe" test "$(count)" = 1000
nohook "$L" --detach "$LW/c"; echo due > "$LW/b/memory/due.md"; check "sync --all con una coppia nuova e due passate" 0 "after 2 passes" "$L" sync --all
expect "una sola registrazione della coppia nuova" test "$(grep "$(cat "$L/.git/worktrees/c/wt-pair-id")" "$H" | grep -c '"registered":true')" = 1
"$RB/ruby" -e 'l = File.binread(ARGV[0]).lines; l[-1] = l[-1].sub("\"time\":\"2".b, "\"time\":\"\xFF".b); File.binwrite(ARGV[0], l.join)' "$H"
check "data non UTF-8: 20 senza backtrace" 20 "not a valid entry" "$L" log
echo tre > "$L/memory/tre.md"; check "la voce dopo la toglie" 0 "[OK]" "$L" sync --all; check "log di nuovo a 0" 0 "[OK]" "$L" log
mv "$H" "$F/history"; mkdir "$H"; echo avviso > "$L/memory/avviso.md"
check "storico non scrivibile: avviso e 0" 0 "[WARNING] cannot write the history" "$L" sync --all
expect "i file sono sincronizzati" test "$(cat "$LW/b/memory/avviso.md")" = avviso
check "log non leggibile: 20" 20 "cannot read" "$L" log
rmdir "$H"; mv "$F/history" "$H"

section "H. Ambiente ostile"
check "repository non ASCII senza locale: 0" 0 "caf" "$F/wörk" log
WTX=(GIT_DIR="$L/.git"); check "nome non UTF-8 con GIT_DIR ereditata: 0" 0 "conflict: memory/$NU (merge conflict)" "$F/wörk" log; WTX=()
run "log da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone8 && cd gone8 && rmdir ../gone8 && exec wt log'

section "I. CLI di wt log <file> e di wt compact"
S="$F/versioni"; SW="$S/.claude/worktrees"; G="$S/.git/unison/history.git"
newrepo "$S"; mkdir -p "$S/memory"; printf 'l1\nl2\nl3\nl4\nl5\nl6\n' > "$S/memory/m.md"
check "help elenca compact" 0 "  compact [--clear]" "$V/cwd" help
check "help compact: che cosa resta dopo --clear" 0 "backups of Unison (.git/unison/pairs)" "$V/cwd" help compact
check "help log: le versioni di un file" 0 "With <file>, wt log shows every saved version" "$V/cwd" help log
check "compact senza wt init: 20" 20 "run 'wt init'" "$S" compact
check "compact con un argomento: 64" 64 "unexpected argument 'x'" "$S" compact x
check "init" 0 "Initialized wt" "$S" init
for bad in "" /etc/passwd ../m.md .; do check "log «$bad»: 64" 64 "must be a path relative to the root" "$S" log "$bad"; done
check "compact senza versioni: 0" 0 "No saved versions in" "$S" compact
check "log di un file senza versioni: 0" 0 "No saved versions of memory/m.md" "$S" log memory/m.md

section "J. Le versioni: prima e dopo la sincronizzazione"
versions() { grep -c '^\[SAVED\]' "$V/out"; }
check "sync --dry-run" 0 "" "$S" sync --dry-run; check "status" 0 "" "$S" status
expect "dry-run e status non salvano" test ! -e "$G"
check "sync senza worktree" 0 "" "$S" sync; check "la versione del main" 0 "main worktree" "$S" log memory/m.md
expect "una versione" test "$(versions)" = 1
expect "history.git leggibile solo dall'utente" test "$(stat -c %a "$G")" = 700
nohook "$S" --detach "$SW/a"; check "sync --all registra a" 0 "[REGISTERED]" "$S" sync --all
sed -i 's/^l1$/hub/' "$S/memory/m.md"; sed -i 's/^l6$/worktree/' "$SW/a/memory/m.md"; mkdir -p "$SW/a/memory/nuova/dentro"; echo n > "$SW/a/memory/nuova/dentro/n.md"
check "sync con un merge e una cartella nuova" 0 "[OK]" "$SW/a" sync
check "log memory/m.md" 0 "[SAVED]" "$SW/a" log memory/m.md
expect "tre versioni: main, main prima del merge, worktree" test "$(versions)" = 3
expect "l'ultima viene dal worktree" test "$(grep '^\[SAVED\]' "$V/out" | tail -1 | cut -d' ' -f3-)" = .claude/worktrees/a
expect "la modifica del main ha la sua versione" has "+hub"
expect "la modifica del worktree ha la sua" has "+worktree"
check "wt log ha i nomi: merge" 0 "  merged: memory/m.md" "$S" log
expect "wt log ha i nomi: file nella cartella nuova" has "  created: memory/nuova/dentro/n.md"
P1=$(print "$G"); check "sync senza cambi" 0 "[OK]" "$S" sync --all
expect "niente di nuovo in history.git" test "$(print "$G")" = "$P1"
echo hub > "$S/memory/c.md"; echo wt > "$SW/a/memory/c.md"; check "conflitto: 10" 10 "memory/c.md" "$S" sync --all
check "resolve --manual" 0 "manual/hub.md" "$SW/a" resolve memory/c.md --manual
check "resolve --local" 0 "[RESOLVED]" "$SW/a" resolve memory/c.md --local
check "la versione risolta viene dal worktree" 0 ".claude/worktrees/a" "$S" log memory/c.md
expect "due versioni" test "$(versions)" = 2
check "wt log dice che il conflitto è chiuso" 0 "  resolved: memory/c.md" "$S" log
mv "$S/memory/c.md" "$F/c.md"; check "cancellazione" 0 "[OK]" "$S" sync --all; check "wt log la nomina" 0 "  deleted: memory/c.md" "$S" log
check "wt remove" 0 "[REMOVED]" "$S" remove "$SW/a"
check "le versioni restano dopo wt remove" 0 "+worktree" "$S" log memory/m.md

section "K. Byte, nomi e configurazione Git ostile"
project() { git -C "$S" status --porcelain --ignored; git -C "$S" for-each-ref; git -C "$S" count-objects -v; sha256sum "$S/.git/config" "$S/.git/HEAD"; }
BEFORE=$(project)
printf '* text eol=lf\n' > "$S/memory/.gitattributes"; printf 'a\r\nb' > "$S/memory/due parole.md"; printf 'x\0\033[31m' > "$S/memory/bin"; echo n > "$S/memory/$NU"; echo q > "$S/memory/git~1"
mkdir -p "$F/xdg/git" "$F/hooks"; printf '* -diff\n' > "$F/xdg/git/attributes"; printf '#!/bin/sh\ntouch "%s/ran"\nexit 1\n' "$F" > "$F/hooks/reference-transaction"; chmod +x "$F/hooks/reference-transaction"
printf '[commit]\n\tgpgsign = true\n[core]\n\tautocrlf = true\n\thooksPath = %s/hooks\n[color]\n\tui = always\n[diff]\n\texternal = false\n[init]\n\tdefaultObjectFormat = sha256\n' "$F" > "$F/gitconfig"
WTX=(GIT_CONFIG_GLOBAL="$F/gitconfig" XDG_CONFIG_HOME="$F/xdg" GIT_EXTERNAL_DIFF=false GIT_DIFF_OPTS=--unified=0)
check "sync con configurazione ostile" 0 "" "$S" sync --all
check "log con configurazione ostile" 0 "+++ b/memory/due parole.md" "$S" log "memory/due parole.md"
cp "$V/out" "$F/ostile"; WTX=()
check "log senza" 0 "" "$S" log "memory/due parole.md"; expect "stesso output" cmp -s "$V/out" "$F/ostile"
expect "nessun hook dell'utente" test ! -e "$F/ran"
git --git-dir "$G" cat-file blob "refs/heads/main:memory/due parole.md" > "$F/blob"; expect "byte identici" cmp -s "$S/memory/due parole.md" "$F/blob"
git --git-dir "$G" cat-file blob refs/heads/main:memory/bin > "$F/blob"; expect "binario identico" cmp -s "$S/memory/bin" "$F/blob"
check "log di un binario" 0 "not a text file: its content is not shown" "$S" log memory/bin
expect "nessun ESC sul terminale" test "$(tr -dc '\033\000' < "$V/out" | wc -c)" = 0
check "log di un nome non UTF-8" 0 "+++ b/memory/$NU" "$S" log "memory/$NU"
expect "repository del progetto identico" test "$BEFORE" = "$(project)"

section "L. Compattazione, lock, cancellazione, danni"
for n in $(seq 1 25); do seq 1 200 | sed "s/^$n\$/cambio $n/" > "$S/memory/l.md"; ( cd "$S" && wtenv wt sync ) >/dev/null 2>&1; done
check "log memory/l.md" 0 "" "$S" log memory/l.md; cp "$V/out" "$F/prima"; expect "25 versioni" test "$(versions)" = 25
PS1=$(print "$S/.git/unison/state")
D1=$(du -s "$G" | cut -f1); check "compact" 0 " -> " "$S" compact
expect "meno spazio" test "$D1" -gt "$(du -s "$G" | cut -f1)"
check "log dopo compact" 0 "" "$S" log memory/l.md; expect "stesse versioni" cmp -s "$V/out" "$F/prima"
expect "wt log e registri invariati" test "$(print "$S/.git/unison/state")" = "$PS1"
sed -i 's/^lock_timeout_seconds:.*/lock_timeout_seconds: 0/' "$S/.git/unison/config.yml"
( exec 9>>"$S/.git/unison/sync.lock"; flock 9; sleep 20 ) & LOCKER=$!
sleep 0.5; check "compact con il lock occupato: 11" 11 "another wt process holds the lock" "$S" compact
check "compact --clear con il lock occupato: 11" 11 "another wt process holds the lock" "$S" compact --clear
check "log <file> con il lock occupato: 0" 0 "[SAVED]" "$S" log memory/l.md
pkill -P "$LOCKER" sleep; wait "$LOCKER" 2>/dev/null
touch "$G/refs/heads/main.lock"; echo lock > "$S/memory/lock.md"
check "un lock di Git rimasto non ferma il salvataggio" 0 "" "$S" sync; check "la versione c'è" 0 "+lock" "$S" log memory/lock.md
mkdir -p "$F/tolti"; mv "$G/refs/heads/main" "$G/packed-refs" "$F/tolti/"; echo danno > "$S/memory/danno.md"
check "history.git rovinato: avviso e 0" 0 "[WARNING] cannot save the shared files" "$S" sync
PG=$(print "$G"); check "compact: 20" 20 "cannot read the last version" "$S" compact
expect "niente cancellato" test "$(print "$G")" = "$PG"
check "compact --clear" 0 "Deleted every saved version" "$S" compact --clear
check "wt log resta" 0 "  merged: memory/m.md" "$S" log
check "sync riparte" 0 "" "$S" sync; check "la prima versione nuova" 0 "+danno" "$S" log memory/danno.md
expect "una sola versione" test "$(versions)" = 1
run "log <file> da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone9 && cd gone9 && rmdir ../gone9 && exec wt log memory/m.md'

section "M. CLI di wt config e di wt tracked"
Q="$F/conf"; QW="$Q/.claude/worktrees"; C="$Q/.git/unison/config.yml"; QX="$Q/.git/info/exclude"
newrepo "$Q"; mkdir -p "$Q/memory" "$Q/docs"; echo m > "$Q/memory/m.md"; echo a > "$Q/docs/a.md"; echo b > "$Q/docs/b.md"
for c in "config show" "config validate" "config edit" tracked "track docs" "untrack docs"; do check "$c senza wt init: 20" 20 "run 'wt init'" "$Q" $c; done
for c in config tracked track untrack; do check "help $c" 0 "Usage: wt $c" "$V/cwd" help $c; expect "help elenca $c" sh -c "( cd '$V/cwd' && env -i PATH='$DEF' GEM_HOME='$V/gh' GEM_PATH='$V/gh' wt help ) | grep -q '^  $c '"; done
check "init" 0 "Initialized wt" "$Q" init; nohook "$Q" --detach "$QW/a"; check "sync --all" 0 "[REGISTERED]" "$Q" sync --all
check "config senza sottocomando: 64" 64 "missing subcommand: show, edit or validate" "$Q" config
check "config bogus: 64" 64 "unknown subcommand 'bogus'" "$Q" config bogus
check "track senza percorso: 64" 64 "missing <path>" "$Q" track; check "untrack con due: 64" 64 "unexpected argument 'b'" "$Q" untrack a b
printf '# mia\nversion: 1\npaths:\n  - CLAUDE.md # istruzioni\n  - memory/\n  - memory/sub\n' > "$C"; check "init dopo la modifica a mano" 0 "" "$Q" init
check "show: valori di default" 0 "max_passes: 5 # default" "$Q" config show; expect "show: percorso del file" has "# $REAL/f7/conf/.git/unison/config.yml"; cp "$V/out" "$F/show"
check "show dal worktree" 0 "" "$QW/a" config show; expect "stesso risultato" cmp -s "$V/out" "$F/show"
check "tracked" 0 "memory" "$QW/a" tracked; expect "tracked: due righe" test "$(wc -l < "$V/out")" = 2
P1=$(print "$Q/.git/unison"); check "validate" 0 "is valid. Shared paths: 2, checked in 2 worktrees" "$Q" config validate; expect "validate non scrive" test "$(print "$Q/.git/unison")" = "$P1"

section "N. wt config edit"
ed() { printf '#!/bin/sh\n%s\n' "$1" > "$F/ed.sh"; chmod +x "$F/ed.sh"; WTX=(GIT_EDITOR="$F/ed.sh" TERM=xterm); }
drafts() { ls "$Q/.git/unison" | grep -c '^config.draft-'; }
sum() { sha256sum "$C" "$QX"; }
ed 'echo "max_pases: 3" >> "$1"'; S1=$(sum); check "testo non valido: 20" 20 'unknown key "max_pases"' "$Q" config edit
expect "configurazione ed esclusioni di prima" test "$(sum)" = "$S1"; expect "una bozza" test "$(drafts)" = 1
ed 'sed -i "s/max_pases/max_passes/" "$1"'; check "la bozza si riapre e diventa la configurazione" 0 "Opening the draft of the last 'wt config edit'" "$Q" config edit
expect "nessuna bozza" test "$(drafts)" = 0; expect "il commento resta" grep -q '^  - CLAUDE.md # istruzioni$' "$C"; WTX=(); check "show" 0 "max_passes: 3" "$Q" config show
ed 'sed -i "s/^  - CLAUDE.md.*/  - docs/" "$1"'; check "un percorso cambiato" 0 "Removed from" "$QW/a" config edit; expect "info/exclude aggiornato" grep -qx /docs "$QX"; WTX=(); check "doctor" 0 "" "$Q" doctor
ed true; check "nessun cambio" 0 "nothing changed" "$Q" config edit; ed ': > "$1"'; check "testo vuoto: rinuncia" 0 "the text is empty" "$Q" config edit
ed 'exit 3'; check "editor fallito: 20" 20 "exited with 3" "$Q" config edit; WTX=(GIT_EDITOR=wt-nessuno); check "editor mancante: 20" 20 "exited with 127" "$Q" config edit
# A draft that opens again counts only when the editor saves it (finding 4 of the review of PR #22).
echo t > "$Q/trk.md"; git -C "$Q" add trk.md; ed 'sed -i "s/^  - memory.*/&\n  - trk.md/" "$1"'; check "percorso tracciato: 20" 20 "trk.md: is tracked by Git" "$Q" config edit
git -C "$Q" rm -q --cached trk.md; S1=$(sum); ed true; check "bozza riaperta e non salvata: 0" 0 "the editor did not save the draft" "$Q" config edit
expect "configurazione di prima" test "$(sum)" = "$S1"; expect "la bozza resta" test "$(drafts)" = 1; ed 'touch "$1"'; check "bozza salvata senza cambi" 0 "Wrote" "$Q" config edit
WTX=(); check "untrack indica la sync" 0 "run 'wt sync --all' for the paths that stay shared" "$Q" untrack trk.md; expect "config.yml di prima" test "$(sum)" = "$S1"; mv "$Q/trk.md" "$F/"
ed "echo '# altro' >> '$C'; echo '# mio' >> \"\$1\""; check "config.yml cambiato intanto: 20" 20 "wt did not overwrite it. Your text is in" "$Q" config edit; expect "il cambio degli altri resta" grep -q '^# altro$' "$C"
mv "$Q"/.git/unison/config.draft-* "$F/"
echo editor > "$Q/memory/e.md"; ed "cd '$Q' && wt sync --all > '$F/durante' 2>&1; echo \$? > '$F/durante.code'; echo '# fine' >> \"\$1\""
check "sync --all con l'editor aperto" 0 "Wrote" "$Q" config edit; expect "la sync esce con 0" test "$(cat "$F/durante.code")" = 0; expect "il file è arrivato" test -e "$QW/a/memory/e.md"
WTX=(); cp "$C" "$F/buona"; echo 'paths: [' > "$C"; for c in "config show" "config validate" tracked; do check "$c con un file rotto: 20" 20 "invalid configuration" "$Q" $c; done
ed "cp '$F/buona' \"\$1\""; check "edit apre un file rotto e lo corregge" 0 "Wrote" "$Q" config edit; WTX=()
VI=; for e in vi vim nvim; do [ -x "/usr/bin/$e" ] && VI=$e && break; done
if command -v tmux >/dev/null && [ -n "$VI" ]; then
  printf '#!/usr/bin/env bash\ncd "%s"\nenv -i HOME="%s" PATH="%s" GEM_HOME="%s" GEM_PATH="%s" TERM=xterm GIT_EDITOR="%s -u NONE" wt config edit\necho $? > "%s"\n' "$Q" "$F/home" "$DEF" "$V/gh" "$V/gh" "$VI" "$F/vi.code" > "$F/vi.sh"
  tmux -L wtverify7 new-session -d -x 120 -y 40 "bash '$F/vi.sh'"; sleep 1.5
  tmux -L wtverify7 send-keys C-c; sleep 0.3; tmux -L wtverify7 send-keys Escape ':$put =\"# da vi\"' Enter ':wq' Enter
  for _ in $(seq 50); do [ -e "$F/vi.code" ] && break; sleep 0.1; done
  expect "vi vero in tmux, con un Ctrl-C: 0" test "$(cat "$F/vi.code" 2>/dev/null)" = 0; expect "il testo di vi è nella configurazione" grep -q '^# da vi$' "$C"
  tmux -L wtverify7 kill-server 2>/dev/null
fi

section "O. wt track e wt untrack"
check "untrack docs" 0 "Its files stay in every worktree" "$Q" untrack docs; expect "i file restano" test -e "$Q/docs/a.md" -a -e "$QW/a/docs/a.md"
expect "Git li mostra" sh -c "git -C '$Q' status --porcelain | grep -q docs"; expect "git worktree remove rifiuta" sh -c "! git -C '$Q' worktree remove '$QW/a' 2>/dev/null"
mv "$QW/a/docs/a.md" "$F/tolto.md"; echo del-worktree >> "$QW/a/docs/b.md"
check "track docs" 0 "Run 'wt sync --all'" "$QW/a" track ./docs/; expect "il commento resta" grep -q '^# mia$' "$C"; check "doctor senza wt init" 0 "" "$Q" doctor
check "status: il cambio di un lato non è un conflitto" 0 "update docs/b.md" "$Q" status; check "status: la copia" 0 "create docs/a.md" "$Q" status
check "sync: niente si cancella" 0 "[OK]" "$Q" sync --all; expect "il file cancellato torna" test -e "$QW/a/docs/a.md" -a -e "$Q/docs/a.md"; expect "la modifica passa" grep -q del-worktree "$Q/docs/b.md"
rm "$QW/a/docs/a.md"; check "sync: una cancellazione vera passa" 0 "[OK]" "$Q" sync --all; expect "cancellato nel main" test ! -e "$Q/docs/a.md"
S1=$(sum); check "track di un percorso interno: 0" 0 "it is inside docs" "$Q" track docs/x; check "track già presente: 0" 0 "already a shared path" "$Q" track docs
git -C "$QW/a" -c user.name=v -c user.email=v@e commit -q --allow-empty -m x; echo t > "$QW/a/solo.md"; git -C "$QW/a" add solo.md
check "track tracciato solo in un worktree: 20" 20 "is tracked by Git in $REAL/f7/conf/.claude/worktrees/a" "$Q" track solo.md; expect "il messaggio dice git rm --cached" grep -q "git rm -r --cached -- solo.md" "$V/err"
for p in ../x /etc .git/x . .claude docs/../x docs/.git; do check "track $p: 20" 20 "invalid shared paths" "$Q" track "$p"; done
check "untrack sconosciuto: 20" 20 "is not a shared path" "$Q" untrack nulla; check "untrack interno: 20" 20 "is inside the shared path docs" "$Q" untrack docs/b.md
echo hub > "$Q/docs/b.md"; echo wt > "$QW/a/docs/b.md"; check "conflitto" 10 "docs/b.md" "$Q" sync --all; check "untrack con un conflitto: 20" 20 "wt resolve docs/b.md --worktree" "$Q" untrack docs
expect "nessun rifiuto ha scritto" test "$(sum)" = "$S1"
git -C "$Q" add -f docs/b.md; git -C "$Q" -c user.name=v -c user.email=v@e commit -q -m docs
check "docs tracciato: sync ferma" 20 "docs: contains files tracked by Git" "$Q" sync --all; check "untrack ne esce, con il conflitto" 0 "stays in 'wt conflicts'" "$Q" untrack docs; check "sync riparte" 0 "[OK]" "$Q" sync --all
printf 'version: 1\npaths:\n  - memory\n  - note\n  - ../up\n' > "$C"; check "untrack con un percorso vietato rimasto" 0 "Removed note" "$Q" untrack note; expect "info/exclude non lo nasconde" sh -c "! grep -q up '$QX'"
printf 'version: 1\npaths:\n  - memory\n' > "$C"
check "untrack dell'ultimo: 20" 20 "the only shared path" "$Q" untrack memory
printf 'version: 1\npaths: [memory]\n' > "$C"; check "lista su una riga: 20" 20 "run 'wt config edit'" "$Q" track note

section "P. Ambiente ostile"
printf 'version: 1\npaths:\n  - memory\n' > "$S/.git/unison/config.yml"
check "track non ASCII senza locale" 0 "Added docs è" "$F/wörk" track "docs è"; check "tracked" 0 "docs è" "$F/wörk" tracked; check "show" 0 "docs è" "$F/wörk" config show; check "untrack" 0 "Removed docs è" "$F/wörk" untrack "docs è"
check "track di un nome non UTF-8: 20" 20 "it must be UTF-8 text" "$F/wörk" track "$NU"
WTX=(GIT_DIR="$Q/.git"); check "track con GIT_DIR ereditata" 0 "caffè/.git/unison/config.yml" "$F/wörk" track note; WTX=()
for c in "config show" tracked "track x" "untrack x"; do run "$c da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone7 && cd gone7 && rmdir ../gone7 && exec wt '"$c"; done

section "Z. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$F/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

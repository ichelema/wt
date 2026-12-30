#!/usr/bin/env bash
# Verify of the phase 4 batches on the installed gem. Batch 4a (PR #6, ICH-727 + ICH-728): wt attach
# and the Git hook post-checkout that wt init installs, driven through git worktree add with the
# installed wt in the PATH of Git. Batch 4b (PR #7, ICH-729 + ICH-730): wt remove and the deletion of
# the stale pairs (groups L, M). Batch 4c (ICH-731): wt list (group N).
# Usage: fase4.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 7 of .claude/skills/verify/SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
# Only ruby: a wt-sync installed by the user puts wt in $RB.
NOWT="$V/f4/ruby-only:/usr/bin"; mkdir -p "$V/f4/ruby-only"; ln -s "$RB/ruby" "$V/f4/ruby-only/ruby"
REAL=$(realpath "$V")
mkdir -p "$V/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0
UNISON_BEFORE=$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)

# wt and the git commands that run the hook see only the clean environment, as a hook or a cron job.
wtenv() { env -i HOME="$V/home" PATH="${WTPATH:-$DEF}" GEM_HOME="$V/gh" GEM_PATH="$V/gh" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "$@"; }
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
# hgit <label> <exit> <needle> <dir> <git args...>: git with the hook on and wt in the PATH.
hgit() { local label=$1 want=$2 needle=$3 dir=$4; shift 4; run "$label" "$want" "$needle" "$dir" git -c user.name=v -c user.email=v@e "$@"; }
expect() { local label=$1; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then OKN=$((OKN + 1)); echo "ok  $label"; else echo "KO  $label"; fi; }
newrepo() { git init -q -b master "$1"; git -C "$1" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init; }
section() { echo; echo "=== $*"; }
pairs() { "$RB/ruby" -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["pairs"].map { it["id"] }.sort.join(",")' "$1/.git/unison/state/pairs.json" 2>/dev/null; }
marker() { cat "$1/.git/worktrees/$2/wt-pair-id" 2>/dev/null; }
sums() { ( cd "$1" && find CLAUDE.md handoff.md memory -printf '%y %p\n' 2>/dev/null | LC_ALL=C sort | while read -r t p; do if [ "$t" = f ]; then echo "$t $p $(sha256sum < "$p" | cut -c1-16)"; else echo "$t $p"; fi; done ) | tr '\n' ' '; }
same() { local first; first=$(sums "$1"); shift; for d in "$@"; do [ "$(sums "$d")" = "$first" ] || return 1; done; }
nohook() { git -C "$1" -c core.hooksPath=/dev/null worktree add -q "${@:2}"; }

R="$V/f4/repo"; W="$R/.claude/worktrees"
mkdir -p "$V/f4"; newrepo "$R"; echo r > "$R/README"; git -C "$R" add README; git -C "$R" -c user.name=v -c user.email=v@e commit -q -m readme
mkdir -p "$R/memory"; echo "# hub" > "$R/CLAUDE.md"; echo a > "$R/memory/a.md"

section "A. CLI di wt attach"
check "help elenca attach" 0 "attach [<path>]" "$V/cwd" help
check "help attach: uso e nota sull'unione" 0 "its first synchronization is a union" "$V/cwd" help attach
check "attach --help" 0 "Usage: wt attach [<path>]" "$V/cwd" attach --help
check "attach con due argomenti: 64" 64 "unexpected argument 'b'" "$R" attach a b
check "attach --json: 64" 64 "invalid option: --json" "$R" attach --json
check "attach --bogus: 64" 64 "invalid option: --bogus" "$R" attach --bogus
check "attach nel main senza wt init: 0 senza scrivere" 0 "the main worktree has no pair: nothing to attach" "$R" attach
expect "attach nel main senza init non crea .git/unison" test ! -e "$R/.git/unison"

section "B. wt init installa l'hook"
check "init: hook installato" 0 "Installed the post-checkout hook: $REAL/f4/repo/.git/hooks/post-checkout" "$R" init
expect "hook eseguibile (0755)" test "$(stat -c %a "$R/.git/hooks/post-checkout")" = 755
expect "adattatore privato (0600)" test "$(stat -c %a "$R/.git/unison/post-checkout")" = 600
expect "l'hook chiama l'adattatore" grep -qF '/unison/post-checkout' "$R/.git/hooks/post-checkout"
HOOKSUM=$(sha256sum "$R/.git/hooks/post-checkout" "$R/.git/unison/post-checkout")
check "secondo init: l'hook esiste già" 0 "The post-checkout hook runs wt" "$R" init
expect "secondo init: hook e adattatore invariati" test "$HOOKSUM" = "$(sha256sum "$R/.git/hooks/post-checkout" "$R/.git/unison/post-checkout")"
check "doctor: hook ok" 0 "ok       hook: $REAL/f4/repo/.git/hooks/post-checkout" "$R" doctor

section "C. git worktree add registra il worktree (T27, T02)"
hgit "worktree add -b: git esce con 0 e registra" 0 "[REGISTERED]" "$R" worktree add -q -b feat "$W/feat"
expect "feat ha i file dell'hub" same "$R" "$W/feat"
expect "feat ha il marcatore della coppia" test -n "$(marker "$R" feat)"
hgit "worktree add --detach: registra" 0 "[REGISTERED]" "$R" worktree add -q --detach "$W/det"
expect "det ha i file dell'hub" same "$R" "$W/det"
PAIRS=$(pairs "$R")
expect "due coppie nel registro" test "$(echo "$PAIRS" | tr ',' '\n' | wc -l)" = 2
hgit "switch nel main: nessun output di wt" 0 "" "$R" switch -q -c other
expect "switch nel main: stderr vuoto" test ! -s "$V/err"
hgit "switch nel worktree: nessun output" 0 "" "$W/det" switch -q --detach master
expect "switch nel worktree: stderr vuoto" test ! -s "$V/err"
hgit "orfano nel main, poi switch: nessun attach" 0 "" "$R" checkout -q --orphan orfano
hgit "switch dall'orfano nel main" 0 "" "$R" switch -q master
expect "switch dall'orfano nel main: stderr vuoto" test ! -s "$V/err"
hgit "worktree add --no-checkout: l'hook non parte" 0 "" "$R" worktree add -q --no-checkout --detach "$W/nock"
expect "no-checkout: nessuna coppia nuova" test "$(pairs "$R")" = "$PAIRS"
echo x >> "$R/README"
hgit "checkout -- file nel main" 0 "" "$R" checkout -q -- README
expect "registro invariato dopo i checkout" test "$(pairs "$R")" = "$PAIRS"
echo "modificato nel worktree" > "$W/feat/memory/a.md"
check "sync --all dopo l'hook: converge" 0 "All replicas hold the same files" "$R" sync --all
expect "il cambio del worktree è nell'hub e in det" same "$W/feat" "$R" "$W/det"

section "D. wt attach esplicito: unione e idempotenza"
nohook "$R" --detach "$W/own"; mkdir -p "$W/own/memory"; echo mio > "$W/own/CLAUDE.md"; echo solo > "$W/own/memory/solo.md"
check "sync --all: worktree con file propri da attaccare (10)" 10 "action: wt attach" "$R" sync --all
CMD=$(grep -a 'action: wt attach' "$V/out" | sed 's/^  action: //')
run "il comando stampato, eseguito da sh: unione con conflitto (10)" 10 "[CONFLICT]" "$R" sh -c "$CMD"
expect "unione: il file solo del worktree arriva nell'hub" test -f "$R/memory/solo.md"
expect "unione: CLAUDE.md resta diverso sui due lati" test "$(cat "$W/own/CLAUDE.md")" = mio
expect "unione: il file dell'hub arriva nel worktree" test -f "$W/own/memory/a.md"
OWN=$(marker "$R" own)
cp "$R/CLAUDE.md" "$W/own/CLAUDE.md"
check "secondo attach dal worktree, file uguali: 0" 0 "synchronization complete" "$W/own/memory" attach
expect "secondo attach: stessa coppia" test "$(marker "$R" own)" = "$OWN"
check "terzo attach di seguito: 0, stessa coppia" 0 "" "$R" attach "$W/own"
expect "terzo attach: stessa coppia" test "$(marker "$R" own)" = "$OWN"
check "attach del main per percorso: 0" 0 "nothing to attach" "$W/own" attach "$R"
check "attach di una cartella qualsiasi: 20" 20 "not a usable linked worktree" "$R" attach "$V/cwd"
check "attach di un percorso inesistente: 20" 20 "not a usable linked worktree" "$R" attach "$V/nope"
check "attach di una sottocartella di un worktree: 20" 20 "not a usable linked worktree" "$R" attach "$W/own/memory"

section "E. Recovery: solo wt attach ne esce (decisione «unione pura»)"
rm -f "$R/.git/unison/pairs/$OWN"/ar*
rm "$W/own/memory/solo.md"; echo nuovo > "$R/memory/nuovo.md"; echo "cambiato nell'hub" > "$R/memory/a.md"
check "sync nel worktree in recovery: 20 con il comando" 20 "starts a new base" "$W/own" sync
check "sync --all: 20" 20 "recovery needed" "$R" sync --all
check "status: 20 con wt attach" 20 "wt attach" "$R" status
expect "il recovery non cambia la coppia" test "$(marker "$R" own)" = "$OWN"
check "attach: generazione nuova, conflitto sul file cambiato (10)" 10 "memory/a.md (no common base)" "$R" attach "$W/own"
expect "attach: marcatore nuovo" test "$(marker "$R" own)" != "$OWN"
expect "attach: il file cancellato torna nel worktree" test -f "$W/own/memory/solo.md"
expect "attach: il file nuovo dell'hub arriva" test -f "$W/own/memory/nuovo.md"
expect "attach: la directory vecchia è cancellata (ICH-729)" test ! -e "$R/.git/unison/pairs/$OWN"

section "F. Fallimenti di wt attach dall'hook: git esce sempre con 0"
# A branch that tracks a shared path, made in a helper worktree with the hook off: a checkout in the
# main worktree would take the file away from the hub.
nohook "$R" -b tracked-old "$V/f4/helper"; mkdir -p "$V/f4/helper/memory"; echo t > "$V/f4/helper/memory/t.md"
git -C "$V/f4/helper" add -f memory/t.md; git -C "$V/f4/helper" -c user.name=v -c user.email=v@e commit -q -m track
git -C "$R" worktree remove --force "$V/f4/helper"
hgit "branch che traccia memory/t.md: git 0, attach 20" 0 "'wt attach' exited with 20" "$R" worktree add -q "$W/trk" tracked-old
expect "il worktree esiste in git worktree list" bash -c "git -C '$R' worktree list | grep -qF '$REAL/f4/repo/.claude/worktrees/trk'"
expect "nessun marcatore nel worktree rifiutato" test -z "$(marker "$R" trk)"
git -C "$R" worktree remove --force "$W/trk"
WTPATH="$NOWT" hgit "wt fuori dal PATH: git 0 con il link per installarlo" 0 "to install wt, see https://ichelema.github.io/wt/#install" "$R" worktree add -q --detach "$W/nowt"
expect "wt fuori dal PATH: nessuna coppia" test -z "$(marker "$R" nowt)"
sed -i 's/^lock_timeout_seconds: .*//' "$R/.git/unison/config.yml"; echo "lock_timeout_seconds: 1" >> "$R/.git/unison/config.yml"
flock "$R/.git/unison/sync.lock" sleep 6 & LOCKER=$!
sleep 0.5
hgit "lock tenuto: git 0, attach 11" 0 "'wt attach' exited with 11" "$R" worktree add -q --detach "$W/locked"
wait "$LOCKER"
check "dopo il lock sync --all registra i worktree rimasti fuori" 10 "" "$R" sync --all
expect "il worktree del lock ora ha una coppia" test -n "$(marker "$R" locked)"

section "G. Hook di altri e core.hooksPath"
H2="$V/f4/foreign"; newrepo "$H2"; printf '#!/bin/sh\necho user hook\n' > "$H2/.git/hooks/post-checkout"; chmod 755 "$H2/.git/hooks/post-checkout"
FSUM=$(sha256sum "$H2/.git/hooks/post-checkout")
check "hook di altri: init lo lascia e stampa la riga" 0 "is not the hook of wt: wt left it as it is" "$H2" init
expect "hook di altri invariato" test "$FSUM" = "$(sha256sum "$H2/.git/hooks/post-checkout")"
check "doctor: warning, codice 0" 0 "warning  hook: add this line to" "$H2" doctor
LINE=$(grep -o 'if wt_adapter=.*fi$' "$V/out" | head -1)
echo "$LINE" >> "$H2/.git/hooks/post-checkout"
hgit "riga aggiunta a mano: worktree add registra" 0 "[REGISTERED]" "$H2" worktree add -q --detach "$V/f4/foreign-w"
expect "l'hook dell'utente gira ancora" grep -qF "user hook" "$V/err"
H3="$V/f4/husky"; newrepo "$H3"; mkdir -p "$H3/.husky"; echo "echo husky" > "$H3/.husky/pre-commit"
git -C "$H3" add .husky; git -C "$H3" -c user.name=v -c user.email=v@e commit -q -m husky; git -C "$H3" config core.hooksPath .husky
check "core.hooksPath: init non scrive e stampa la riga" 0 "core.hooksPath is set: wt did not write a hook" "$H3" init
expect "core.hooksPath: git status pulito" test -z "$(git -C "$H3" status --porcelain)"
expect "core.hooksPath: nessun hook in .git/hooks" test ! -e "$H3/.git/hooks/post-checkout"
check "core.hooksPath: doctor warning con codice 0" 0 "warning  hook: add this line to $REAL/f4/husky/.husky/post-checkout and make it executable" "$H3" doctor
H4="$V/f4/nolock"; newrepo "$H4"; printf '#!/bin/sh -e\necho user\n%s\n' "$LINE" > "$H4/.git/hooks/post-checkout"; chmod 755 "$H4/.git/hooks/post-checkout"
hgit "riga in fondo a un hook sh -e senza wt init: git 0" 0 "user" "$H4" worktree add -q --detach "$V/f4/nolock-w"
expect "senza wt init: nessun messaggio di wt" bash -c "! grep -q 'wt:' '$V/err'"

section "H. Ambiente ostile"
hgit "nome non ASCII con l'hook: registra" 0 "[REGISTERED]" "$R" worktree add -q --detach "$W/università è"
expect "nome non ASCII: file dell'hub" test -f "$W/università è/memory/nuovo.md"
NU="$W/w"$'\xff'"rk"
hgit "nome non UTF-8 con l'hook: registra" 0 "[REGISTERED]" "$R" worktree add -q --detach "$NU"
expect "nome non UTF-8: file dell'hub" test -f "$NU/memory/nuovo.md"
run "GIT_DIR ereditata: git worktree add da fuori registra" 0 "[REGISTERED]" "$V/cwd" env GIT_DIR="$R/.git" git worktree add -q --detach "$W/gitdir"
expect "GIT_DIR ereditata: coppia del worktree giusto" test -n "$(marker "$R" gitdir)"
run "directory corrente cancellata: 20" 20 "" "$V/cwd" sh -c 'mkdir gone && cd gone && rmdir ../gone && exec wt attach'
S256="$V/f4/sha256"; git init -q -b master --object-format=sha256 "$S256"; git -C "$S256" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$S256/memory"; echo s > "$S256/memory/s.md"
check "init in un repository SHA-256" 0 "Installed the post-checkout hook" "$S256" init
hgit "SHA-256: worktree add registra" 0 "[REGISTERED]" "$S256" worktree add -q --detach "$V/f4/sha256-w"

section "I. Ctrl-C durante wt attach (tmux)"
C="$V/f4/ctrlc"; newrepo "$C"; mkdir -p "$C/memory/many"
for i in $(seq 1 6000); do echo "$i" > "$C/memory/many/$i.md"; done
( cd "$C" && wtenv wt init >/dev/null )
nohook "$C" --detach "$C/.claude/worktrees/big"
# bash, as in fase3.sh: wt catches the signal and exits with 130, and bash goes on to write the code.
cat > "$V/f4/ctrlc.sh" <<EOF
cd "$C" && env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt attach "$C/.claude/worktrees/big" > "$V/ctrlc.out" 2>&1; echo "\$?" > "$V/ctrlc.code"
EOF
tmux -L wtverify4 new-session -d -s v -x 200 -y 20 "bash '$V/f4/ctrlc.sh'"
sleep 0.8; tmux -L wtverify4 send-keys -t v C-c
for _ in $(seq 1 300); do [ -s "$V/ctrlc.code" ] && break; sleep 0.1; done
tmux -L wtverify4 kill-server 2>/dev/null
expect "Ctrl-C: codice 130" test "$(cat "$V/ctrlc.code" 2>/dev/null)" = 130
expect "Ctrl-C: una riga wt: interrupted" grep -qF "wt: interrupted" "$V/ctrlc.out"
check "dopo Ctrl-C un nuovo attach completa" 0 "" "$C" attach "$C/.claude/worktrees/big"
expect "dopo Ctrl-C: repliche identiche" same "$C" "$C/.claude/worktrees/big"

# A repository with wt init and the shared files, for the groups of batches 4b and 4c.
setup() { newrepo "$1"; mkdir -p "$1/memory"; echo "# hub" > "$1/CLAUDE.md"; echo a > "$1/memory/a.md"; ( cd "$1" && wtenv wt init >/dev/null ); }
# Type, mode, modification and change time, size and path of every entry of the state of wt.
state() { find "$1/.git/unison" -printf '%y %m %T@ %C@ %s %p\n' | LC_ALL=C sort | sha256sum; }

section "L. wt remove (lotto 4b, ICH-730)"
L="$V/f4/rm"; LW="$L/.claude/worktrees"; setup "$L"
check "help elenca remove" 0 "remove <path> [--json] [--quiet]" "$V/cwd" help
check "remove senza argomento: 64" 64 "missing <path>" "$L" remove
check "remove con due argomenti: 64" 64 "unexpected argument 'b'" "$L" remove a b
for t in ok conf rel js qu git gone; do nohook "$L" --detach "$LW/$t"; done
nohook "$L" --detach "$LW/outer"; nohook "$L" --detach "$LW/outer/inner"
NUL="$LW/n"$'\xff'"me"; nohook "$L" --detach "$NUL"
check "sync --all registra tutti" 0 "All replicas hold the same files" "$L" sync --all
OKID=$(marker "$L" ok)
echo "cambiato in ok" > "$LW/ok/memory/a.md"
check "remove: sincronizza, rimuove, cancella la coppia (T16, T35)" 0 "[REMOVED] .claude/worktrees/ok: worktree removed" "$L" remove "$LW/ok"
expect "remove: il cambio del worktree è nell'hub" grep -qF "cambiato in ok" "$L/memory/a.md"
expect "remove: la cartella del worktree non c'è più" test ! -e "$LW/ok"
expect "remove: pairs/<id> cancellata subito" test ! -e "$L/.git/unison/pairs/$OKID"
expect "remove: riga [DELETED] della coppia rimossa" grep -qF "pair $OKID deleted (its worktree was removed)" "$V/out"
echo "hub" > "$L/memory/c.md"; echo "worktree" > "$LW/conf/memory/c.md"
check "remove con un conflitto: 10, bloccata (T15)" 10 "the worktree was not removed" "$L" remove "$LW/conf"
expect "conflitto: il worktree resta" test -d "$LW/conf/memory"
rm "$LW/conf/memory/c.md"; cp "$L/memory/c.md" "$LW/conf/memory/c.md"
check "remove con percorso relativo dal main" 0 "[REMOVED]" "$L" remove .claude/worktrees/rel
check "remove --json" 0 '"removed":true' "$L" remove "$LW/js" --json
expect "remove --json: documento JSON valido" "$RB/ruby" -rjson -e 'exit(JSON.parse(File.read(ARGV[0]))["ok"] == true)' "$V/out"
check "remove --quiet: resta [REMOVED]" 0 "[REMOVED]" "$L" remove "$LW/qu" --quiet
echo nuovo > "$LW/git/untracked.txt"
check "remove: Git rifiuta un file non tracciato (20)" 20 "git worktree remove" "$L" remove "$LW/git"
expect "Git rifiuta: il worktree resta con il suo file" test -f "$LW/git/untracked.txt"
rm "$LW/git/untracked.txt"
check "remove di un worktree che ne contiene un altro: 20" 20 "is inside it" "$L" remove "$LW/outer"
expect "worktree esterno intatto" test -d "$LW/outer/inner/memory"
check "remove del main: 20" 20 "the main worktree cannot be removed" "$L" remove "$L"
check "remove di una cartella qualsiasi: 20" 20 "not a linked worktree" "$L" remove "$V/cwd"
rm -rf "$LW/gone"
check "remove di un worktree con la cartella sparita: 20 con git worktree prune" 20 "git worktree prune" "$L" remove "$LW/gone"
flock "$L/.git/unison/sync.lock" sleep 4 & LOCKER=$!
sleep 0.5
sed -i 's/^lock_timeout_seconds: .*//' "$L/.git/unison/config.yml"; echo "lock_timeout_seconds: 1" >> "$L/.git/unison/config.yml"
check "remove con il lock tenuto: 11" 11 "another wt process holds the lock" "$L" remove "$LW/git"
wait "$LOCKER"
check "remove di un nome non UTF-8 senza locale" 0 "[REMOVED]" "$L" remove "$NUL"
expect "nome non UTF-8: cartella rimossa" test ! -e "$NUL"
run "remove da una directory corrente cancellata: 20" 20 "No such file or directory" "$V/cwd" sh -c "mkdir gone && cd gone && rmdir ../gone && exec wt remove '$LW/git'"

section "M. Cancellazione delle coppie orfane e ritirate (lotto 4b, ICH-729)"
M="$V/f4/stale"; MW="$M/.claude/worktrees"; setup "$M"
for t in orph retired keep; do nohook "$M" --detach "$MW/$t"; done
check "sync --all registra" 0 "" "$M" sync --all
ORPH=$(marker "$M" orph); RET=$(marker "$M" retired)
git -C "$M" worktree remove --force "$MW/orph"
check "status: [MISSING] con la cancellazione annunciata" 0 "the next wt sync deletes it" "$M" status
check "sync --dry-run: [MISSING] senza cancellare" 0 "the next wt sync deletes it" "$M" sync --dry-run
expect "status e dry-run non cancellano" test -d "$M/.git/unison/pairs/$ORPH"
check "sync --all: [DELETED] dell'orfana (T35)" 0 "pair $ORPH deleted (its worktree is no longer listed by Git)" "$M" sync --all
expect "orfana: pairs/<id> cancellata" test ! -e "$M/.git/unison/pairs/$ORPH"
git -C "$M" worktree remove --force "$MW/retired"; nohook "$M" --detach "$MW/retired"
check "attach del worktree ricreato: [DELETED] della generazione ritirata" 0 "pair $RET deleted (replaced by a new registration)" "$M" attach "$MW/retired"
expect "ritirata: pairs/<id> vecchia cancellata" test ! -e "$M/.git/unison/pairs/$RET"
mkdir -m 700 "$M/.git/unison/pairs/0123456789abcdef"
check "sync: cancella una directory che nessuna coppia nomina" 0 "pairs/0123456789abcdef: state directory that no pair names deleted" "$M" sync --all
mkdir -m 700 "$M/.git/unison/pairs/not-an-id"
check "sync: lascia un nome che non è un id" 0 "" "$M" sync --all
expect "nome che non è un id: resta" test -d "$M/.git/unison/pairs/not-an-id"

section "N. wt list (lotto 4c, ICH-731)"
LS="$V/f4/list"; LSW="$LS/.claude/worktrees"; setup "$LS"
REALLS="$REAL/f4/list"
check "help elenca list" 0 "list " "$V/cwd" help
check "help list: uso e nota" 0 "never the shared files, and takes no lock" "$V/cwd" help list
check "list con un argomento: 64" 64 "unexpected argument 'x'" "$LS" list x
check "list --json: 64" 64 "invalid option: --json" "$LS" list --json
check "list --quiet: 64" 64 "invalid option: --quiet" "$LS" list --quiet
NOINIT="$V/f4/list-noinit"; newrepo "$NOINIT"
check "list senza wt init: 20" 20 "run 'wt init'" "$NOINIT" list
expect "list senza wt init: nessuno stato creato" test ! -e "$NOINIT/.git/unison"
nohook "$LS" -b feat "$LSW/feat"; nohook "$LS" --detach "$LSW/conf"; nohook "$LS" --detach "$LSW/pruned"; nohook "$LS" --detach "$LSW/orph"
NUN="$LSW/w"$'\xff'"rk"; nohook "$LS" -b "caf"$'\xe9' "$NUN"
check "sync --all registra" 0 "" "$LS" sync --all
echo "hub" > "$LS/memory/c.md"; echo "worktree" > "$LSW/conf/memory/c.md"
check "sync --all con un conflitto: 10" 10 "" "$LS" sync --all
nohook "$LS" --detach "$LSW/new"
mkdir -p "$LSW/new/memory"; echo segreto > "$LSW/new/memory/s.md"; chmod 000 "$LSW/new/memory/s.md"
PRUNED=$(marker "$LS" pruned); ORPHL=$(marker "$LS" orph)
rm -rf "$LSW/pruned"; git -C "$LS" worktree remove --force "$LSW/orph"
check "list: 0 anche con un conflitto e un file illeggibile" 0 "[HUB] $REALLS: master" "$LS" list
cp "$V/out" "$V/list-main.out"
expect "list: feat registrato con il branch" grep -qF "[REGISTERED] .claude/worktrees/feat: feat; last result " "$V/list-main.out"
expect "list: conflitto dell'ultimo risultato" grep -qE '^\[REGISTERED\] \.claude/worktrees/conf: detached [0-9a-f]{7}; last result .* conflict$' "$V/list-main.out"
expect "list: worktree nuovo non registrato con il rimando" grep -qF "[NOT REGISTERED] .claude/worktrees/new: detached " "$V/list-main.out"
expect "list: worktree prunable" grep -qF "[PRUNABLE] .claude/worktrees/pruned: detached " "$V/list-main.out"
expect "list: coppia del prunable come [MISSING], non orfana" bash -c "grep -F 'pair $PRUNED has no usable worktree' '$V/list-main.out' | grep -vqF 'the next wt sync deletes it'"
expect "list: orfana con la cancellazione annunciata" bash -c "grep -F 'pair $ORPHL has no usable worktree' '$V/list-main.out' | grep -qF 'the next wt sync deletes it'"
expect "list: nome e branch non UTF-8 byte per byte" grep -qaF "[REGISTERED] .claude/worktrees/w"$'\xff'"rk: caf"$'\xe9'"; last result" "$V/list-main.out"
expect "list: stderr vuoto" test ! -s "$V/err"
check "list da un worktree: 0" 0 "" "$LSW/feat/memory" list
expect "list da un worktree: lo stesso elenco" cmp -s "$V/out" "$V/list-main.out"
run "list con GIT_DIR di un altro repository: lo stesso elenco" 0 "" "$LSW/feat" env GIT_DIR="$NOINIT/.git" wt list
expect "GIT_DIR ereditata: lo stesso elenco" cmp -s "$V/out" "$V/list-main.out"
rm -f "$LS/.git/unison/sync.lock"; BEFORE=$(state "$LS")
check "list due volte: prima" 0 "" "$LS" list
check "list due volte: seconda" 0 "" "$LS" list
expect "list due volte: .git/unison identico (mtime e ctime)" test "$BEFORE" = "$(state "$LS")"
expect "list non crea sync.lock" test ! -e "$LS/.git/unison/sync.lock"
expect "list non cancella l'orfana" test -d "$LS/.git/unison/pairs/$ORPHL"
flock "$LS/.git/unison/sync.lock" sleep 4 & LOCKER=$!
sleep 0.5; T0=$(date +%s%N)
check "list con il lock tenuto: 0" 0 "[HUB]" "$LS" list
expect "list con il lock tenuto: risponde in meno di 2 s" test $(( ($(date +%s%N) - T0) / 1000000 )) -lt 2000
wait "$LOCKER"
cp "$LS/.git/unison/state/results.json" "$V/results.bak"; echo "non json" > "$LS/.git/unison/state/results.json"
check "list con results.json non valido: 20 con l'elenco" 20 "last result unknown" "$LS" list
expect "results.json non valido: riga [ERROR]" grep -qF "[ERROR] $REALLS/.git/unison/state/results.json: invalid results" "$V/out"
cp "$V/results.bak" "$LS/.git/unison/state/results.json"
chmod 000 "$LS/.git/worktrees/feat/wt-pair-id"
check "list con un marcatore illeggibile: 20 con la riga [ERROR]" 20 "[ERROR] .claude/worktrees/feat: feat; cannot read the marker" "$LS" list
chmod 600 "$LS/.git/worktrees/feat/wt-pair-id"
run "list da una directory corrente cancellata: 20" 20 "cannot list the worktrees" "$V/cwd" sh -c 'mkdir gone && cd gone && rmdir ../gone && exec wt list'
chmod 600 "$LSW/new/memory/s.md"

section "K. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

#!/usr/bin/env bash
# Verify of the phase 4 batches on the installed gem. Batch 4a (PR #6, ICH-727 + ICH-728): wt attach
# and the Git hook post-checkout that wt init installs, driven through git worktree add with the
# installed wt in the PATH of Git.
# Usage: fase4.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 7 of SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
NOWT="$RB:/usr/bin"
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
check "attach: generazione nuova, conflitto sul file cambiato (10)" 10 "memory/a.md (contents changed on both sides)" "$R" attach "$W/own"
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
WTPATH="$NOWT" hgit "wt fuori dal PATH: git 0 con il comando d'installazione" 0 "gem install wt-sync" "$R" worktree add -q --detach "$W/nowt"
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

section "K. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

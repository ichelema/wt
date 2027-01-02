#!/usr/bin/env bash
# Verify of the phase 8 batches on the installed gem. ICH-808: a file that changes while wt sync merges
# or copies it (groups A to I). ICH-842 and ICH-843: the one form of config.yml, signals to wt alone, private
# directories and YAML that a loader cannot build (groups J to M), also with the binary of Spinel as $V/bin/wt.
# ICH-845: wt config edit where sh is dash (group N). ICH-883: wt prune (group O). ICH-846: the messages that say
# how to install wt, and the command of the README for the binary (group P). ICH-894: how many times wt opens a shared
# file, and what uses the one reading before Unison (group Q).
# Usage: fase8.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 11 of .claude/skills/verify/SKILL.md.
V=$1
RB=$2
REAL=$(realpath "$V")
F="$V/f8"
mkdir -p "$F/home" "$F/bin" "$V/cwd"
DEF="$F/bin:$V/bin:$RB:/usr/bin"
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
section() { echo; echo "=== $*"; }
nohook() { git -C "$1" -c core.hooksPath=/dev/null worktree add -q "${@:2}"; }
has() { grep -qF -- "$1" "$V/out" "$V/err"; }
hasnt() { ! has "$1"; }
same() { cmp -s "$1" "$2"; }
no_temporaries() { [ -z "$(find "$@" -name .git -prune -o -name '.unison.*' -print)" ]; }

# The agent: while the merge helper runs `git merge-file`, this git first runs the script $AGENT, when
# it exists. Every other command is the one of Git alone.
AGENT="$REAL/f8/agent.sh"
cat > "$F/bin/git" <<EOF
#!/bin/sh
if [ "\$1" = merge-file ] && [ -f "$AGENT" ]; then /bin/sh "$AGENT"; fi
exec /usr/bin/git "\$@"
EOF
chmod +x "$F/bin/git"
once() { printf '%s\nrm -f "%s"\n' "$1" "$AGENT" > "$AGENT"; }   # at the first merge only
always() { printf '%s\n' "$1" > "$AGENT"; }                      # at every merge
calm() { rm -f "$AGENT"; }

# text <n>=<line>...: nine lines with some of them replaced.
text() { local i a l; for i in 1 2 3 4 5 6 7 8 9; do l="line $i"; for a in "$@"; do [ "${a%%=*}" = "$i" ] && l=${a#*=}; done; printf '%s\n' "$l"; done; }

R="$F/repo"; W="$R/.claude/worktrees"; A="$W/a"
git init -q -b master "$R"; git -C "$R" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
echo .claude/worktrees > "$R/.gitignore"; git -C "$R" add .gitignore; git -C "$R" -c user.name=v -c user.email=v@e commit -q -m ignore
mkdir -p "$R/memory"; text > "$R/memory/a.md"; text > "$R/memory/b.md"; text > "$R/CLAUDE.md"
check "init" 0 "Initialized wt" "$R" init
nohook "$R" --detach "$A"; check "sync --all registra a" 0 "[REGISTERED]" "$R" sync --all
# reset <file>...: both replicas hold the nine lines again, with the same permissions and the base of the pair.
reset() { local f; calm; for f in "$@"; do cp -p "$R/$f" "$A/$f"; done; ( cd "$R" && wtenv wt sync --all ) >/dev/null 2>&1; for f in "$@"; do text 5=reset > "$R/$f"; done; ( cd "$R" && wtenv wt sync --all ) >/dev/null 2>&1; for f in "$@"; do text > "$R/$f"; done; ( cd "$R" && wtenv wt sync --all ) >/dev/null 2>&1 || echo "KO  reset $*"; }
diverge() { text 1=hub > "$R/$1"; text 5=worktree > "$A/$1"; }

section "A. Un cambio durante il merge: secondo tentativo"
diverge memory/a.md; text 5=worktree 9=agent > "$F/late"; once "cp '$REAL/f8/late' '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'"
check "riga lontana nel worktree: 0" 0 "[OK]" "$A" sync
text 1=hub 5=worktree 9=agent > "$F/want"
expect "le tre modifiche nell'hub" same "$F/want" "$R/memory/a.md"; expect "le tre modifiche nel worktree" same "$F/want" "$A/memory/a.md"
reset memory/a.md; diverge memory/a.md; text 1=hub 9=agent > "$F/late"; once "cp '$REAL/f8/late' '$REAL/f8/repo/memory/a.md'"
check "riga lontana nell'hub: 0" 0 "[OK]" "$A" sync; expect "le tre modifiche nel worktree" same "$F/want" "$A/memory/a.md"
reset memory/a.md; diverge memory/a.md; text 9=agent > "$F/late"; once "cp '$REAL/f8/late' '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'"
check "l'agente toglie la sua riga: 0" 0 "[OK]" "$A" sync; text 1=hub 9=agent > "$F/want"
expect "la riga tolta non torna" same "$F/want" "$A/memory/a.md"; expect "né nell'hub" same "$F/want" "$R/memory/a.md"
reset memory/a.md; diverge memory/a.md; text 2=agent 5=worktree > "$F/late"; once "cp '$REAL/f8/late' '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'"
check "riga vicina: conflitto normale, 10" 10 "memory/a.md (merge conflict)" "$A" sync
expect "versione dell'agente intatta" same "$F/late" "$A/memory/a.md"; text 1=hub > "$F/want"; expect "hub intatto" same "$F/want" "$R/memory/a.md"
check "wt diff mostra la versione dell'agente e la base" 0 "+agent" "$A" diff memory/a.md
expect "nessun temporaneo" no_temporaries "$R"
reset memory/a.md; check "conflitto chiuso" 0 "" "$R" conflicts --all

section "B. Il file cambia a ogni tentativo: 11"
diverge memory/a.md; always "echo late >> '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'"
check "sync: 11" 11 "[CHANGED] .claude/worktrees/a: memory/a.md: changed during the synchronization; run 'wt sync' again" "$A" sync
expect "il messaggio nomina il file" has "wt: a shared file changed during the synchronization: not converged: memory/a.md; run 'wt sync' again"
expect "due tentativi" test "$(grep -c late "$A/memory/a.md")" = 2; expect "hub intatto" same "$F/want" "$R/memory/a.md"
expect "nessun errore interno di Unison" hasnt "Internal error"; expect "nessun temporaneo" no_temporaries "$R"
check "status: 11" 11 "[LAST CHANGED] .claude/worktrees/a: memory/a.md" "$R" status
check "list: 0 con l'esito" 0 "changed" "$R" list; check "log" 0 "1 file changed meanwhile" "$R" log
check "sync --quiet: 11 con la riga" 11 "[CHANGED]" "$A" sync --quiet
check "sync --json: 11" 11 '"outcome":"changed"' "$A" sync --json; tr -d ' \n' < "$V/out" > "$F/json"
expect "JSON: ok false e code 11" grep -q '"ok":false,"code":11' "$F/json"
check "sync --all: 11" 11 "not converged: memory/a.md" "$R" sync --all; expect "nessuna convergenza dichiarata" hasnt "All replicas hold"
check "attach: 11" 11 "[CHANGED]" "$R" attach "$A"
check "remove: 11, il worktree resta" 11 "a shared file changed during the synchronization" "$R" remove "$A"; expect "worktree ancora lì" test -d "$A/memory"
printf '{"cwd":"%s","tool_input":{"command":"git worktree remove %s"}}' "$REAL/f8/repo" "$A" > "$F/in"
run "pre-tool-use blocca con 2" 2 "a replica changed during the synchronization: run the command again." "$R" sh -c "wt hook pre-tool-use < '$REAL/f8/in'"; expect "con il file" has "[CHANGED]"
printf '{"cwd":"%s","session_id":"s"}' "$REAL/f8/repo" > "$F/in"
run "stop: 0 e nessun testo" 0 "" "$R" sh -c "wt hook stop < '$REAL/f8/in'"; expect "stop non scrive niente" test ! -s "$V/out" -a ! -s "$V/err"
calm; cp "$A/memory/a.md" "$F/tail"; check "sync calma: 0" 0 "[OK]" "$A" sync
expect "tutte le modifiche nei due lati" same "$A/memory/a.md" "$R/memory/a.md"
expect "con le righe dell'agente" test "$(grep -c late "$R/memory/a.md")" = "$(grep -c late "$F/tail")"; expect "e quella dell'hub" grep -qx hub "$R/memory/a.md"
check "status torna a 0" 0 "nothing to synchronize" "$R" status

section "C. Un file cancellato durante il merge: 20, un solo tentativo"
reset memory/a.md; diverge memory/a.md; echo x > "$F/count"; always "echo x >> '$REAL/f8/count'; rm -f '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'"
check "20" 20 "memory/a.md: deleted during the merge; run 'wt sync' again" "$A" sync
expect "un solo merge" test "$(wc -l < "$F/count")" = 2; text 1=hub > "$F/want"; expect "hub intatto" same "$F/want" "$R/memory/a.md"
calm; check "la sync dopo: conflitto delete/modify" 10 "conflicting updates" "$A" sync

section "D. Una copia semplice che cambia"
reset memory/a.md memory/b.md; text 5=hub > "$R/memory/a.md"; text 5=worktree > "$A/memory/a.md"; text 1=hub > "$R/memory/b.md"
text 9=agent > "$F/late"; once "cp '$REAL/f8/late' '$REAL/f8/repo/.claude/worktrees/a/memory/b.md'"
check "destinazione cambiata: resta solo il conflitto di a.md" 10 "memory/a.md (merge conflict)" "$A" sync; expect "b.md non è un errore" hasnt "[ERROR]"
text 1=hub 9=agent > "$F/want"; expect "b.md unito nei due lati" sh -c "cmp '$F/want' '$R/memory/b.md' && cmp '$F/want' '$A/memory/b.md'"
reset memory/a.md memory/b.md; text 5=hub > "$R/memory/a.md"; text 5=worktree > "$A/memory/a.md"; text 1=hub > "$R/memory/b.md"
always "echo late >> '$REAL/f8/repo/memory/b.md'"
check "sorgente che cambia sempre: 10 vince su 11" 10 "[CHANGED] .claude/worktrees/a: memory/b.md" "$A" sync; expect "con il conflitto" has "[CONFLICT] .claude/worktrees/a: memory/a.md"
calm; check "poi b.md arriva" 10 "" "$A" sync; expect "b.md uguale nei due lati" same "$R/memory/b.md" "$A/memory/b.md"
reset memory/a.md memory/b.md

section "E. Un worktree che non si può scrivere resta 20"
mkdir -p "$R/memory/sub"; text > "$R/memory/sub/c.md"; check "cartella nuova" 0 "[OK]" "$R" sync --all
diverge memory/sub/c.md; always "chmod 555 '$REAL/f8/repo/.claude/worktrees/a/memory/sub'"
check "20 con il messaggio di prima" 20 "New archives are not identical." "$A" sync; expect "non è un cambio" hasnt "[CHANGED]"
calm; chmod 755 "$A/memory/sub"; check "poi 0" 0 "[OK]" "$A" sync; expect "uguali" same "$R/memory/sub/c.md" "$A/memory/sub/c.md"

section "I. Il merge arriva solo nell'hub: cambia il permesso, che l'helper non guarda"
toggle="if [ \"\$(stat -c %a '$REAL/f8/repo/.claude/worktrees/a/memory/a.md')\" = 600 ]; then chmod 640 '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'; else chmod 600 '$REAL/f8/repo/.claude/worktrees/a/memory/a.md'; fi"
reset memory/a.md memory/b.md; diverge memory/a.md; text 5=hub > "$R/memory/b.md"; text 5=worktree > "$A/memory/b.md"; always "$toggle"
check "un conflitto nella stessa esecuzione: 10 subito" 10 "[CONFLICT] .claude/worktrees/a: memory/b.md (merge conflict)" "$A" sync; expect "con il file cambiato" has "[CHANGED] .claude/worktrees/a: memory/a.md"
check "la voce c'è già" 0 "memory/b.md" "$R" conflicts --all
reset memory/a.md memory/b.md; diverge memory/a.md; always "$toggle"
check "due merge di fila solo nell'hub: 11" 11 "[CHANGED]" "$A" sync; calm
check "la base c'è ancora: la sync dopo unisce" 0 "[OK]" "$A" sync; text 1=hub 5=worktree > "$F/want"; expect "nei due lati" sh -c "cmp '$F/want' '$R/memory/a.md' && cmp '$F/want' '$A/memory/a.md'"
reset memory/a.md memory/b.md; diverge memory/a.md; diverge memory/b.md   # b.md goes at the second merge, its own
always "$toggle; if [ -e '$REAL/f8/second' ]; then rm -f '$REAL/f8/repo/.claude/worktrees/a/memory/b.md'; fi; touch '$REAL/f8/second'"
check "un file cancellato nella stessa esecuzione: 20" 20 "memory/b.md: deleted during the merge" "$A" sync; expect "con il file cambiato" has "[CHANGED] .claude/worktrees/a: memory/a.md"
reset memory/a.md memory/b.md

section "F. I temporanei di Unison"
H=$(ls "$R"/.git/unison/pairs/*/ | grep -E '^ar[0-9a-f]{32}$' | head -1); H=${H#ar}; Z=$(printf '0%.0s' $(seq 32))
for f in ".unison.CLAUDE.md.$H" "memory/.unison.a.md.$H" ".unison.CLAUDE.md.$Z" "memory/.unison.a.md.$Z"; do echo half > "$A/$f.unison.tmp"; done
mkdir "$A/memory/.unison.d.$H.unison.tmp"; echo half > "$A/memory/.unison.d.$H.unison.tmp/x"; chmod 555 "$A/memory/.unison.d.$H.unison.tmp"
check "status li elenca" 0 ".unison.CLAUDE.md.$H.unison.tmp; wt sync moves it" "$A" status; expect "ma non quelli di altri" hasnt "$Z"
check "sync li sposta" 0 "memory/.unison.a.md.$H.unison.tmp moved to" "$A" sync
expect "i tre non ci sono più" test -z "$(find "$A" -name "*$H*")"; expect "quelli di altri restano" test "$(find "$A" -name "*$Z*" | wc -l)" = 2
rm "$A/.unison.CLAUDE.md.$Z.unison.tmp" "$A/memory/.unison.a.md.$Z.unison.tmp"
expect "il contenuto è nello stato" test "$(cat "$R"/.git/unison/state/merge-leftovers/*/file 2>/dev/null | grep -c half)" -ge 2
expect "git status del worktree pulito" test -z "$(git -C "$A" status --porcelain)"

section "G. Un agente che scrive in un istante qualsiasi (40 giri)"
codes=""; wrong=0
for i in $(seq 40); do
  reset CLAUDE.md; diverge CLAUDE.md
  ( cd "$A" && wtenv wt sync ) >"$V/out" 2>"$V/err" & pid=$!
  while [ ! -e "$R/.unison.merge1-CLAUDE.md" ] && kill -0 $pid 2>/dev/null; do :; done
  sleep "0.$(printf '%03d' $((RANDOM % 160)))"
  sed '9s/.*/agent/' "$A/CLAUDE.md" > "$F/late"; cat "$F/late" > "$A/CLAUDE.md"
  wait $pid; codes="$codes $?"
  ( cd "$A" && wtenv wt sync ) >"$V/out" 2>"$V/err" || wrong=$((wrong + 1))
  text 1=hub 5=worktree 9=agent > "$F/want"
  { same "$F/want" "$A/CLAUDE.md" && same "$F/want" "$R/CLAUDE.md" && no_temporaries "$R" && [ -z "$(git -C "$A" status --porcelain)" ]; } || wrong=$((wrong + 1))
done
echo "info: codici della prima sync:$(printf '%s\n' $codes | sort | uniq -c | awk '{printf " %s=%s", $2, $1}')"
expect "la prima sync esce sempre con 0" test -z "$(printf '%s\n' $codes | grep -v '^0$')"
expect "dopo la seconda: tutte le modifiche nei due lati, nessun temporaneo" test "$wrong" = 0

section "H. Ambiente ostile, senza locale"
O="$F/wörk ñ"; git init -q -b master "$O"; git -C "$O" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$O/memory"; NU=$(printf 'memory/caf\351.md'); text > "$O/$NU"; check "init" 0 "Initialized wt" "$O" init
nohook "$O" --detach "$F/outer ñ"; nohook "$O" --detach "$F/outer ñ/inner"; check "due worktree, uno dentro l'altro" 0 "[REGISTERED]" "$O" sync --all
text 1=hub > "$O/$NU"; text 5=worktree > "$F/outer ñ/inner/$NU"; text 5=worktree 9=agent > "$F/late"
once "cp '$REAL/f8/late' '$REAL/f8/outer ñ/inner/$NU'"
WTX=(GIT_DIR="$O/.git" GIT_WORK_TREE="$O"); check "nome non UTF-8, GIT_DIR ereditata, worktree annidato: 0" 0 "[OK]" "$F/outer ñ/inner" sync; WTX=()
text 1=hub 5=worktree 9=agent > "$F/want"; expect "tutte le modifiche" sh -c "cmp '$F/want' '$O/$NU' && cmp '$F/want' '$F/outer ñ/inner/$NU'"
run "sync da una directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone8 && cd gone8 && rmdir ../gone8 && exec wt sync'
calm

section "J. config.yml: una sola forma, e mai una lista diversa (ICH-842)"
Q="$F/q è"; git init -q -b master "$Q"; git -C "$Q" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$Q/memory"; text > "$Q/memory/a.md"; check "init" 0 "Initialized wt" "$Q" init
nohook "$Q" --detach "$F/qw"; check "sync --all" 0 "[REGISTERED]" "$Q" sync --all
C="$Q/.git/unison/config.yml"; GOOD=$(cat "$C"); LIST=$'version: 1\npaths:\n  - memory\n'; BRACES='{version: 1, paths: [memory]}'
FORM='wt reads one form of this file: each "key: value" on a line of its own, without braces, tags or anchors on the keys'
printf '%s\n' "$BRACES" > "$C"
for c in "config validate" "config show" tracked status "sync --all" "track notes" "untrack memory" init doctor; do check "graffe: wt $c dà 20" 20 "$FORM" "$Q" $c; done
expect "graffe: il file resta com'era" test "$(cat "$C")" = "$BRACES"
printf '{"tool_name":"Bash","tool_input":{"command":"git worktree remove %s"},"cwd":"%s"}' "$F/qw" "$Q" > "$F/hook.json"
run "graffe: l'hook blocca git worktree remove" 2 "$FORM" "$Q" sh -c "wt hook pre-tool-use < '$F/hook.json'"
printf '#!/bin/sh\nprintf "%%s\\n" "%s" > "$1"\n' "$BRACES" > "$F/braces"; chmod +x "$F/braces"; printf '%s\n' "$GOOD" > "$C"
WTX=(GIT_EDITOR="$F/braces"); check "config edit rifiuta le graffe" 20 "$FORM" "$Q" config edit; WTX=()
expect "config edit: il file resta valido" test "$(cat "$C")" = "$GOOD"
for sep in '\342\200\250' '\342\200\251' '\302\205' '\r'; do
  printf "%s# nota${sep}paths: [evil]\n" "$LIST" > "$C"; check "seconda lista dopo $sep: 20" 20 'key "paths" appears more than once' "$Q" sync --all
done
printf '%s---\n' "$LIST" > "$C"; check "secondo documento vuoto: 20" 20 "must contain one YAML document" "$Q" tracked
printf '# unit\340\n%s' "$LIST" > "$C"; check "commento Latin-1: 20 senza backtrace" 20 "the text is not valid UTF-8" "$Q" status
printf '\377\376v\000\000\330a\000' > "$C"; check "UTF-16 rotto: 20 senza backtrace" 20 "invalid configuration" "$Q" status
printf '' > "$C"; check "file vuoto: 20" 20 "must be a YAML mapping" "$Q" status
printf 'version: 1\npaths: [\n  memory, # x\n  docs\n]\n' > "$C"; check "lista fra parentesi su più righe" 0 "docs" "$Q" tracked
check "track non sa cambiarla e lo dice" 20 "run 'wt config edit'" "$Q" track notes
printf '\357\273\277version: 1\r\npaths:\r\n- memory # x\r\n' > "$C"; check "BOM e fine riga di Windows: track" 0 "Added notes" "$Q" track notes
printf '\357\273\277version: 1\r\npaths:\r\n- memory # x\r\n- notes\r\n' > "$F/want"; expect "track cambia una riga sola" same "$F/want" "$C"
check "untrack la toglie" 0 "Removed" "$Q" untrack notes; printf '%s\n' "$GOOD" > "$C"

section "K. Un segnale al solo wt mentre Unison lavora (ICH-843)"
mkdir -p "$F/slow"; cat > "$F/slow/unison" <<EOF
#!/bin/sh
touch "\$MARK.ready"; sleep 0.5; /usr/bin/unison "\$@"; code=\$?; touch "\$MARK.ended"; exit \$code
EOF
chmod +x "$F/slow/unison"
# signalled <label> <exit> <"" or nohup> <signal>...: wt starts with INT and QUIT as in a terminal.
signalled() {
  local label=$1 want=$2 how=$3 mark="$F/slow/$RANDOM$RANDOM" s code pid; shift 3
  echo "$label $RANDOM" > "$Q/memory/s.md"
  python3 -I -c 'import os, resource, signal, sys
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
for s in (signal.SIGINT, signal.SIGQUIT): signal.signal(s, signal.SIG_DFL)
if sys.argv[1]: signal.signal(signal.SIGHUP, signal.SIG_IGN)
os.chdir(sys.argv[2]); os.execvp(sys.argv[3], sys.argv[3:])' "$how" "$Q" env -i MARK="$mark" HOME="$F/home" PATH="$F/slow:$DEF" \
    GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt sync --all >"$V/out" 2>"$V/err" &
  pid=$!
  for _ in $(seq 1 500); do [ -e "$mark.ready" ] && break; sleep 0.02; done
  for s in "$@"; do kill -"$s" $pid; sleep 0.1; done
  wait $pid; code=$?
  expect "$label: esce con $want" test "$code" = "$want"
  expect "$label: Unison è arrivato alla fine e ha copiato il file" sh -c "test -e '$mark.ended' && cmp '$Q/memory/s.md' '$F/qw/memory/s.md'"
  expect "$label: nessun backtrace" sh -c "! grep -q '\.rb' '$V/err'"
  check "$label: la coppia è pronta" 0 "[OK]" "$Q" sync --all
}
exec 3>&2 2>/dev/null   # bash reports every job that a signal ended
signalled INT 130 "" INT; signalled "INT INT" 130 "" INT INT; signalled TERM 143 "" TERM; signalled HUP 129 "" HUP
signalled QUIT 131 "" QUIT; signalled "HUP INT" 129 "" HUP INT; signalled "nohup e HUP" 0 nohup HUP HUP
exec 2>&3 3>&-

section "L. Le cartelle di wt restano private con ogni umask (ICH-842)"
U="$F/umask"; git init -q -b master "$U"; git -C "$U" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$U/memory/sub/deep"; text > "$U/memory/sub/deep/a.md"
run "init con umask 000" 0 "Initialized wt" "$U" sh -c 'umask 000; exec wt init'
nohook "$U" --detach "$F/uw"; run "sync --all con umask 000" 0 "[REGISTERED]" "$U" sh -c 'umask 000; exec wt sync --all'
echo x > "$F/uw/memory/.unison.merge1-x"; run "avanzo spostato con umask 000" 0 "[LEFTOVER]" "$U" sh -c 'umask 000; exec wt sync --all'
for d in "" /pairs /state /conflicts /state/merge-leftovers; do expect "0700: .git/unison$d" test "$(stat -c %a "$U/.git/unison$d")" = 700; done

section "M. YAML che un lettore non sa costruire (ICH-842)"
mkdir -p "$Q/memory/y"; i=0
for special in 'id: 99999999999999999999999999' 'x: !ruby/object:Object {}' 'x: !!set {a, b}' 'x: !!omap [a: 1]' 'x: *unknown' 'day: 2026-12-15'; do
  i=$((i + 1)); f="memory/y/$i.yml"; printf '%s\na: 1\n\n\nb: 2\n' "$special" > "$Q/$f"; ( cd "$Q" && wtenv wt sync --all ) >/dev/null 2>&1
  printf '%s\na: hub\n\n\nb: 2\n' "$special" > "$Q/$f"; printf '%s\na: 1\n\n\nb: tree\n' "$special" > "$F/qw/$f"
  check "si unisce: $special" 0 "[OK]" "$F/qw" sync; printf '%s\na: hub\n\n\nb: tree\n' "$special" > "$F/want"
  expect "le due modifiche nei due lati" sh -c "cmp '$F/want' '$Q/$f' && cmp '$F/want' '$F/qw/$f'"
done
f=memory/y/z.yml; printf 'a:\n\n\nb: 2\n' > "$Q/$f"; ( cd "$Q" && wtenv wt sync --all ) >/dev/null 2>&1
printf 'a: 1\n\n\nb: 2\n' > "$Q/$f"; printf 'a:\n\n  x: 1\n\nb: 2\n' > "$F/qw/$f"
check "un merge che rompe la sintassi resta un conflitto" 10 "invalid YAML after merge" "$F/qw" sync
printf 'a: [\n' > "$F/bad.yml"; printf 'a: !!set {x}\nb: 2\n' > "$F/good.yml"
check "resolve --manual" 0 "" "$F/qw" resolve $f --manual
check "resolve --apply rifiuta un YAML rotto" 20 "is not valid YAML" "$F/qw" resolve $f --apply "$F/bad.yml"
check "resolve --apply accetta un !!set" 0 "[RESOLVED]" "$F/qw" resolve $f --apply "$F/good.yml"
expect "la versione unita è nei due lati" sh -c "cmp '$F/good.yml' '$Q/$f' && cmp '$F/good.yml' '$F/qw/$f'"

section "N. wt config edit con una shell che aspetta l'editor, come dash (ICH-845)"
# A sh that does not become the last command of -c and ends on a Ctrl-C that came meanwhile. DASH=<file> is the real one.
mkdir -p "$F/dash"
printf '%s\n' '#!/bin/sh' 'command=$2; shift 3; trap caught=1 INT; eval "$command"; status=$?' \
  '[ -z "$caught" ] || { trap - INT; kill -INT $$; }' 'exit $status' > "$F/dash/sh"
[ -z "${DASH:-}" ] || cp "$DASH" "$F/dash/sh"
chmod +x "$F/dash/sh"
C="$R/.git/unison/config.yml"
# edit_in_tmux <editor> <keys of tmux...>: wt config edit in a terminal; its exit status goes to $F/n.code, stderr to $V/err.
edit_in_tmux() {
  local editor=$1 key; shift
  : > "$F/n.code"; : > "$V/out"
  printf '#!/usr/bin/env bash\ncd "%s"\nenv -i HOME="%s" PATH="%s" GEM_HOME="%s" GEM_PATH="%s" TERM=xterm GIT_EDITOR="%s" wt config edit 2> "%s"\necho $? > "%s"\n' \
    "$R" "$F/home" "$F/dash:$DEF" "$V/gh" "$V/gh" "$editor" "$V/err" "$F/n.code" > "$F/n.sh"
  tmux -L wtverify8 new-session -d -x 120 -y 40 "bash '$F/n.sh'"; sleep 1.5
  for key in "$@"; do tmux -L wtverify8 send-keys "$key"; sleep 0.3; done
  for _ in $(seq 50); do [ -s "$F/n.code" ] && break; sleep 0.1; done
  tmux -L wtverify8 kill-server 2>/dev/null
}
ends() { test "$(cat "$F/n.code" 2>/dev/null)" = "$1"; }
no_draft() { [ -z "$(find "$R/.git/unison" -maxdepth 1 -name 'config.draft-*')" ]; }
cp "$C" "$F/n.before"
expect "tmux e /usr/bin/vim ci sono, o le loro prove mancano" sh -c "command -v tmux && test -x /usr/bin/vim"
if command -v tmux >/dev/null && [ -x /usr/bin/vim ]; then
  # vim reads Ctrl-C as a key: it is a signal, for the shell too, while a command of vim runs.
  edit_in_tmux "vim -u NONE" ':$put =\"# da vim\"' Enter ':!sleep 20' Enter C-c Enter ':wq' Enter
  expect "vim vero, Ctrl-C su un suo comando e poi :wq: 0" ends 0; expect "il testo salvato è nella configurazione" grep -q '^# da vim$' "$C"
  cp "$C" "$F/n.before"; edit_in_tmux "vim -u NONE" ':$put =\"# no\"' Enter ':!sleep 20' Enter C-c Enter ':q!' Enter
  expect "vim vero, Ctrl-C su un suo comando e poi :q!: 0" ends 0; expect "configurazione invariata" cmp "$C" "$F/n.before"
  edit_in_tmux "vim -u NONE" Escape ':cq' Enter
  expect "vim che esce con un errore: 20" ends 20; expect "lo dice" has "exited with 1"; expect "nessuna bozza" no_draft
fi
if command -v tmux >/dev/null; then
  printf '#!/bin/sh\nexec sleep 30\n' > "$F/n.editor"; chmod +x "$F/n.editor"; edit_in_tmux "$F/n.editor" C-c
  expect "Ctrl-C che chiude l'editor: 20" ends 20; expect "lo dice" has "exited with 130"
  expect "configurazione invariata" cmp "$C" "$F/n.before"; expect "nessuna bozza" no_draft
  : > "$V/out"; : > "$V/err"
fi

section "O. wt prune (ICH-883)"
O="$F/o/sbè"; OW="$F/o/w1"; S="$O/.git/unison"; mkdir -p "$F/o"
git init -q -b master "$O"; git -C "$O" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$O/memory"; echo a > "$O/memory/a.md"; echo b > "$O/memory/b.md"; echo x > "$O/memory/città.md"
check "init" 0 "Initialized wt" "$O" init
nohook "$O" --detach "$OW"; nohook "$O" --detach "$F/o/w2"; check "sync --all" 0 "[REGISTERED]" "$O" sync --all
check "niente da cancellare" 0 "Nothing to delete" "$O" prune
ids() { ( cd "$O" && wtenv wt conflicts --all --json ) | sed -n 's/.*"conflicts":\[{"id":"\([^"]*\)".*/\1/p'; }
echo hub > "$O/memory/a.md"; echo tree > "$OW/memory/a.md"; check "un conflitto" 10 "[CONFLICT]" "$O" sync --all; CLOSED=$(ids)
check "--manual" 0 "" "$OW" resolve memory/a.md --manual; echo segreto > "$S/conflicts/$CLOSED/manual/merged.md"
check "conflitto aperto: resta" 0 "[SKIPPED] .git/unison/conflicts/$CLOSED: memory/a.md of $REAL/f8/o/w1: the conflict is open" "$O" prune
expect "con la copia dell'agente" test -f "$S/conflicts/$CLOSED/manual/merged.md"
check "--root lo chiude" 0 "[RESOLVED]" "$OW" resolve memory/a.md --root
rm "$F/o/w2/memory/città.md"; check "una cancellazione arriva all'hub" 0 "" "$O" sync --all
git -C "$O" worktree remove --force "$F/o/w2"; check "la copia si tiene" 0 "[KEPT]" "$O" sync --all
echo meta > "$O/memory/.unison.merge1-a.md"; check "un residuo si sposta" 0 "[LEFTOVER]" "$O" sync --all
echo hub > "$O/memory/b.md"; echo tree > "$OW/memory/b.md"; check "un altro conflitto" 10 "[CONFLICT]" "$O" sync --all; OPEN=$(ids)
STATUS=$( cd "$O" && wtenv wt status )
listing() { ( cd "$S" && find . -path ./sync.lock -prune -o -type f -print0 | sort -z | xargs -0 sha256sum ); }
listing > "$F/o/before"
check "--dry-run: il conflitto chiuso" 0 "[PENDING] .git/unison/conflicts/$CLOSED: memory/a.md of" "$O" prune --dry-run
expect "--dry-run: la copia con il suo nome" has "kept copies of memory/città.md"; expect "--dry-run: il residuo" has "leftover memory/.unison.merge1-a.md of"
expect "--dry-run: quello aperto" has "[SKIPPED] .git/unison/conflicts/$OPEN:"
listing > "$F/o/after"; expect "--dry-run non cambia niente" same "$F/o/before" "$F/o/after"
check "--json" 0 '"dry_run":true' "$O" prune --dry-run --json
exec 9<> "$S/sync.lock"; flock 9; sed -i.bak 's/lock_timeout_seconds: 30/lock_timeout_seconds: 0/' "$S/config.yml"
check "lock occupato: 11" 11 "another wt process holds the lock" "$O" prune; exec 9>&-; mv "$S/config.yml.bak" "$S/config.yml"
mkdir -p "$F/o/fuori"; echo fuori > "$F/o/fuori/f"; chmod 555 "$F/o/fuori"; ln -s "$F/o/fuori" "$S/conflicts/$CLOSED/manual/link"
chmod 500 "$S/conflicts"; check "registro non scrivibile: 20" 20 "(conflict $CLOSED): Permission denied" "$OW" prune
chmod 700 "$S/conflicts"; expect "le altre copie cancellate lo stesso" test -z "$(ls -A "$S/state/kept" "$S/state/merge-leftovers" | grep -v ':$')"
check "secondo prune: il resto" 0 "[DELETED] .git/unison/conflicts/$CLOSED:" "$OW" prune
expect "il bersaglio del link resta" grep -q fuori "$F/o/fuori/f"; expect "con i suoi permessi" test "$(stat -c %a "$F/o/fuori")" = 555
expect "il segreto non c'è più" sh -c "! grep -rq segreto '$S'"; expect "il conflitto aperto resta" test -d "$S/conflicts/$OPEN"
expect "wt status dice lo stesso" test "$STATUS" = "$( cd "$O" && wtenv wt status )"
check "e si risolve ancora" 0 "" "$OW" resolve memory/b.md --manual; check "con --local" 0 "[RESOLVED]" "$OW" resolve memory/b.md --local
WTX=(LC_ALL=C); check "senza locale" 0 "[DELETED] .git/unison/conflicts/$OPEN:" "$O" prune; WTX=()
run "directory corrente cancellata: 20" 20 "wt: " "$V/cwd" sh -c 'mkdir gone8 && cd gone8 && rmdir ../gone8 && exec wt prune'
check "opzione sconosciuta: 64" 64 "Usage: wt prune [--dry-run] [--json]" "$O" prune --all; chmod 755 "$F/o/fuori"

section "P. Installazione: i messaggi e il comando del README (ICH-846)"
P="$F/p/caffè"; ADAPTER="$P/.git/unison/post-checkout"; SITE="https://ichelema.github.io/wt/#install"
# git, sh, unison and Ruby, without wt.
NOWT="$F/p/ruby:/usr/bin"; mkdir -p "$F/p/ruby" "$P"; ln -s "$RB/ruby" "$F/p/ruby/ruby"
git init -q -b master "$P"; git -C "$P" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
last_word() { [ "$(tail -1 "$1" | awk '{print $NF}')" = "$SITE" ]; }
check "init" 0 "Initialized wt" "$P" init; cp "$ADAPTER" "$F/p/adapter"
check "wt doctor" 0 "ok       git: " "$P" doctor
if [ "$(head -c 4 "$V/bin/wt" | tail -c 3)" = ELF ]; then expect "il binario non controlla Ruby" hasnt "ruby"
else expect "la gem controlla Ruby" has "ok       ruby: "; fi
WTX=("PATH=$NOWT"); run "wt doctor senza wt nel PATH: 0" 0 "warning  wt: wt is not in the PATH" "$P" "$V/bin/wt" doctor
expect "il link è l'ultima parola" last_word "$V/out"; expect "non nomina la gem" hasnt "gem install"
run "in JSON" 0 "to install wt, see $SITE\"}" "$P" "$V/bin/wt" doctor --json
run "fuori da un repository: 20, con lo stesso avviso" 20 "to install wt, see $SITE" "$V/cwd" "$V/bin/wt" doctor
WTX+=(LC_ALL=C); run "senza locale" 0 "to install wt, see $SITE" "$P" "$V/bin/wt" doctor
for path in "$NOWT" ${DASH:+"$F/dash:$NOWT"}; do   # with the real dash the adapter runs in it
  WTX=("PATH=$path"); run "git worktree add senza wt nel PATH: 0" 0 "wt: post-checkout: wt is not in the PATH: " "$P" git worktree add -q --detach "$F/p/w${#path}"
  expect "il link è l'ultima parola" last_word "$V/err"; expect "non nomina la gem" hasnt "gem install"; expect "una riga sola" test "$(wc -l < "$V/err")" = 1
done
WTX=(); check "i worktree entrano con la sync dopo" 0 "[REGISTERED]" "$P" sync --all
# The adapter of wt 0.3.1, in a repository that wt init prepared before.
sed -i "s|: the new worktree gets the shared files at the next 'wt sync --all'; to install wt, see $SITE|: install it with 'gem install wt-sync'; the new worktree gets the shared files at the next 'wt sync --all'|" "$ADAPTER"
expect "l'adattatore ha il testo della 0.3.1" grep -q "gem install wt-sync" "$ADAPTER"
check "wt doctor lo segnala" 0 "post-checkout is missing or old: run 'wt init'" "$P" doctor
check "wt init lo aggiorna" 0 "" "$P" init; expect "con il testo nuovo" same "$F/p/adapter" "$ADAPTER"
check "wt doctor è d'accordo" 0 "ok       hook: " "$P" doctor

# The command of the README runs docs/public/install.sh, as the site publishes it. Here the script comes on stdin too, and
# a folder for each state of the release is in place of GitHub.
HERE=$(cd "$(dirname "$0")/../.." && pwd)
SITE_PAGE="$HERE/docs/src/content/docs/index.md"
for page in "$HERE/README.md" "$SITE_PAGE"; do
  expect "${page##*/} ha il comando" grep -qx 'curl -fsSL https://ichelema.github.io/wt/install.sh | sh' "$page"
done
expect "la sezione del sito che lo script nomina c'è" grep -qx '### Gem' "$SITE_PAGE"
mkdir "$F/p/pack" "$F/p/broken-wt"; cp "$V/bin/wt" "$F/p/pack/wt"; printf '#!/bin/sh\nexit 1\n' > "$F/p/broken-wt/wt"; chmod +x "$F/p/broken-wt/wt"
for state in good empty bad nosum broken; do
  REL="$F/p/$state/ichelema/wt/releases/latest/download"; mkdir -p "$REL"
  sed "s|https://github.com|file://$REAL/f8/p/$state|" "$HERE/docs/public/install.sh" > "$F/p/install-$state"
  case $state in empty) continue ;; broken) from="$F/p/broken-wt" ;; *) from="$F/p/pack" ;; esac
  tar -C "$from" -czf "$REL/wt-linux-x86_64.tar.gz" wt
  [ $state = nosum ] || ( cd "$REL" && sha256sum wt-linux-x86_64.tar.gz > wt-linux-x86_64.tar.gz.sha256 )
  [ $state != bad ] || printf x >> "$REL/wt-linux-x86_64.tar.gz"
done
head -c $(($(wc -c < "$F/p/install-good") / 2)) "$F/p/install-good" > "$F/p/install-half"
# install <label> <exit> <text> <state> [shell], in the home $H. ~/.local/bin is not in the PATH, as before the second
# login on Ubuntu and Debian; $OTHER is a folder before the rest of the PATH.
OTHER=; install() { mkdir -p "$H/here"; WTX=("HOME=$H" "PATH=$OTHER$NOWT"); run "$1" "$2" "$3" "$H/here" sh -c "'${5:-sh}' < '$F/p/install-$4'"; WTX=(); }
clean() { expect "nessun file lasciato" test -z "$(ls -A "$H/here"; ls -A "$H/.local/bin" 2>/dev/null | grep -vx wt)"; }
kept() { expect "resta il wt installato" grep -q newer "$H/.local/bin/wt"; clean; }
H="$F/p/home"; install "release senza binario: niente" 1 "cannot download" empty; expect "niente in ~/.local/bin" test ! -e "$H/.local/bin/wt"; clean
install "prima installazione" 0 "Installed wt " good; expect "dice del PATH" has "is not in your PATH: log in again"; clean
expect "è il wt della release" same "$H/.local/bin/wt" "$V/bin/wt"
OTHER="$H/.local/bin:"; install "di nuovo, con il PATH" 0 "Installed wt " good; expect "due righe" test "$(wc -l < "$V/out")" = 2
mkdir "$F/p/other"; printf '#!/bin/sh\necho another\n' > "$F/p/other/wt"; chmod +x "$F/p/other/wt"; OTHER="$F/p/other:"
install "con un altro wt davanti" 0 "Your shell runs another wt, $F/p/other/wt" good; OTHER=
[ -z "${DASH:-}" ] || install "con dash" 0 "Installed wt " good "$F/dash/sh"
# An update that fails: the installed wt stays.
printf '#!/bin/sh\necho newer\n' > "$H/.local/bin/wt"
install "aggiornamento, release senza binario" 1 "cannot download" empty; kept
install "aggiornamento, archivio rovinato" 1 "does not match" bad; kept
install "aggiornamento, manca il checksum" 1 "cannot download" nosum; kept
install "aggiornamento, il binario non parte" 1 "does not start here" broken; kept
install "aggiornamento, script interrotto a metà" 2 "" half; kept
printf '#!/bin/sh\n[ "$1" = -m ] && echo aarch64 || echo Linux\n' > "$F/p/other/uname"; chmod +x "$F/p/other/uname"; OTHER="$F/p/other:"
install "su ARM" 1 "no binary for aarch64" good; OTHER=; kept
install "aggiornamento riuscito" 0 "Installed wt " good; expect "wt è quello della release" same "$H/.local/bin/wt" "$V/bin/wt"; clean

section "Q. Una lettura sola prima di Unison (ICH-894)"
# The hub and three worktrees, with a file of each kind: empty, longer than one reading, executable, a link, a name that
# is not UTF-8. wt prints the paths of Git, without the links of $V.
Q="$REAL/f8/q/hub"; Q1="$REAL/f8/q/w1"; Q2="$REAL/f8/q/w2"; Q3="$REAL/f8/q/w3"; Q4="$REAL/f8/q/w4"; mkdir -p "$Q/memory/d" "$F/q/bin"
git init -q -b master "$Q"; git -C "$Q" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
for f in CLAUDE.md memory/a.md memory/b.md memory/d/x.md memory/run.sh "$NU"; do text > "$Q/$f"; done
chmod 755 "$Q/memory/run.sh"; : > "$Q/memory/empty.md"; { head -c 2999999 /dev/urandom; printf A; } > "$Q/memory/big.bin"; ln -s a.md "$Q/memory/link"
check "init" 0 "Initialized wt" "$Q" init
for f in "$Q1" "$Q2" "$Q3"; do nohook "$Q" --detach "$f"; done
commits() { git --git-dir "$Q/.git/unison/history.git" rev-list --count refs/heads/main; }
check "sync --all registra tre worktree" 0 "[REGISTERED] $Q3" "$Q" sync --all; SAVED=$(commits); check "senza cambi" 0 "All replicas hold the same files after 1 pass" "$Q" sync --all
# traced <label> <text> <dir> <command...>: as run with 0; the files that wt opens, and not Git or Unison, go to $F/q/opened.
traced() {
  local label=$1 needle=$2 dir=$3; shift 3
  run "$label" 0 "$needle" "$dir" strace -f -Y -qq -e trace=open,openat -e signal=none -o "$F/q/trace" "$@"
  grep -vE '^[0-9]+<(unison|git)>' "$F/q/trace" > "$F/q/opened"
}
# opened <times> <replica>...: every file of the replicas. strace writes a byte that is not ASCII in octal.
opened() {
  local times=$1 root file; shift
  for root in "$@"; do
    for file in CLAUDE.md memory/{a.md,b.md,d/x.md,run.sh,empty.md,big.bin} 'memory/caf\351.md'; do
      [ "$(grep -cF "\"$root/$file\"" "$F/q/opened")" = "$times" ] || return 1
    done
  done
}
if command -v strace >/dev/null; then
  traced "sync --all sotto strace" "All replicas hold" "$Q" wt sync --all; expect "ogni file aperto 3 volte nell'hub e in ogni worktree" opened 3 "$Q" "$Q1" "$Q2" "$Q3"
  printf '{"cwd":"%s","session_id":"s"}' "$Q" > "$F/in"; traced "hook stop" "" "$Q" sh -c "wt hook stop < '$REAL/f8/in'"; expect "3 volte anche alla fine di un turno" opened 3 "$Q" "$Q1" "$Q2" "$Q3"
  traced "sync in un worktree" "[OK]" "$Q1" wt sync; expect "sync di una coppia: una volta nell'hub e nel worktree" opened 1 "$Q" "$Q1"; expect "mai negli altri" opened 0 "$Q2" "$Q3"
  traced "status" "nothing to synchronize" "$Q" wt status; expect "status: una volta" opened 1 "$Q" "$Q1" "$Q2" "$Q3"
  traced "sync --all --dry-run" "" "$Q" wt sync --all --dry-run; expect "--dry-run: una volta" opened 1 "$Q" "$Q1" "$Q2" "$Q3"
else
  echo "info  strace manca: aperture non contate"
fi
# The SHA-1 that the saved versions compare comes from that reading. With a wrong one every synchronization saves a
# version, and wt log <file> does not show it: the bytes are the same.
saved() { local want=$1 f; shift; for f in "$@"; do [ "$( ( cd "$Q" && wtenv wt log "$f" ) | grep -c '^\[SAVED\]' )" = "$want" ] || return 1; done; }
last_byte() { printf '%s' "$2" | dd of="$1/memory/big.bin" bs=1 seek=2999999 conv=notrunc 2>/dev/null; }
expect "le sync senza cambi non salvano niente" test "$(commits)" = "$SAVED"
expect "una versione di ogni file" saved 1 CLAUDE.md memory/{a.md,b.md,d/x.md,run.sh,empty.md,big.bin,link} "$NU"
chmod 755 "$Q/memory/a.md"; last_byte "$Q" B; echo x > "$Q/memory/empty.md"; ln -sfn d/x.md "$Q/memory/link"; text 5=hub > "$Q/$NU"
check "cambi nell'hub: permesso, ultimo byte, file vuoto, link, nome non UTF-8" 0 "All replicas hold" "$Q" sync --all
SAVED=$(commits); check "di nuovo" 0 "All replicas hold" "$Q" sync --all; expect "la seconda non salva niente" test "$(commits)" = "$SAVED"
expect "due versioni di ognuno" saved 2 memory/{a.md,big.bin,empty.md,link} "$NU"; expect "una degli altri" saved 1 CLAUDE.md memory/{b.md,d/x.md,run.sh}
check "la versione del permesso" 0 "new mode 100755" "$Q" log memory/a.md; expect "viene dall'hub" hasnt "$Q1"
last_byte "$Q2" C; check "l'ultimo byte in w2" 0 "All replicas hold" "$Q" sync --all; expect "la terza versione" saved 3 memory/big.bin
check "viene da w2" 0 " $Q2" "$Q" log memory/big.bin
git --git-dir "$Q/.git/unison/history.git" cat-file blob refs/heads/main:memory/big.bin > "$F/q/blob"; expect "con i byte del file" same "$F/q/blob" "$Q/memory/big.bin"
# The names in wt log. news puts in $V/out what wt log says since the last call.
SEEN=0; news() { ( cd "$Q" && wtenv wt log ) > "$F/q/log"; tail -n +$((SEEN + 1)) "$F/q/log" > "$V/out"; SEEN=$(wc -l < "$F/q/log"); }
times() { [ "$(grep -cFx -- "$2" "$V/out")" = "$1" ]; }
everywhere() { local r; for r in "$Q" "$Q1" "$Q2" "$Q3"; do same "$F/want" "$r/$1" || return 1; done; }
news; for f in "$Q1" "$Q2"; do text 5=same > "$f/memory/b.md"; echo own > "$f/memory/own-${f##*/}.md"; done
check "la stessa modifica in due worktree, e un file nuovo in ognuno" 0 "after 2 passes" "$Q" sync --all; news
expect "la modifica ha un nome solo per le due coppie che la copiano" times 2 "  updated: memory/b.md"
expect "ogni file nuovo ne ha tre" sh -c "test \$(grep -c '^  created: memory/own-w[12].md\$' '$V/out') = 6"; expect "nient'altro" test "$(grep -c '^  ' "$V/out")" = 8
for f in "$Q" "$Q1"; do echo meta > "$f/memory/.unison.merge1-b.md"; done; echo n > "$Q/memory/n.md"
check "un residuo di merge nell'hub e in w1" 0 "[LEFTOVER] $Q1" "$Q" sync --all; news
expect "non è un file cancellato" hasnt "deleted:"; expect "il file nuovo ha il suo nome" times 3 "  created: memory/n.md"
check "log memory" 0 "+++ b/memory/n.md" "$Q" log memory; expect "il residuo non ha versioni" hasnt ".unison.merge1"
# A line with the same size, and the time that the file had.
for f in "$Q":MAIN "$Q2":TREE; do
  word=${f##*:}; f=${f%:*}/memory/b.md; stat -c '%s %y' "$f" > "$F/q/stat"; text 5=$word > "$F/want"; cat "$F/want" > "$f"; touch -d "$(cut -d' ' -f2- "$F/q/stat")" "$f"
  expect "b.md riscritto: stessa dimensione e stessa data" test "$(stat -c '%s %y' "$f")" = "$(cat "$F/q/stat")"
  check "$word: sync --all" 0 "All replicas hold" "$Q" sync --all; expect "in ogni replica" everywhere memory/b.md; news; expect "con il suo nome" times 3 "  updated: memory/b.md"
  check "e la sua versione" 0 "+$word" "$Q" log memory/b.md
done
# locked <label> <text> <dir> <args of wt...>: as check with 20, while nobody can read the files of LOCK. No replica changes.
replicas() { ( cd "$F/q" && find hub/CLAUDE.md hub/memory w?/CLAUDE.md w?/memory -type f -print0 | sort -z | xargs -0 sha256sum ); }
locked() { local before; before=$(replicas); chmod 0 "${LOCK[@]}"; check "$1" 20 "$2" "$3" "${@:4}"; chmod 755 "${LOCK[@]}"; expect "nessuna replica è cambiata" test "$before" = "$(replicas)"; }
echo w > "$Q1/memory/wait-w.md"; echo h > "$Q/memory/wait-h.md"; HUB_ERROR="wt: cannot read $Q/memory/a.md: Permission denied"
LOCK=("$Q/memory/a.md"); locked "a.md illeggibile nell'hub: sync --all" "$HUB_ERROR" "$Q" sync --all
locked "sync in w1" "$HUB_ERROR" "$Q1" sync; locked "attach" "$HUB_ERROR" "$Q" attach "$Q1"; locked "remove" "$HUB_ERROR" "$Q" remove "$Q1"
git init -q "$Q2/memory/repo"; locked "con un repository Git in w2: il primo problema è quello dell'hub" "$HUB_ERROR" "$Q" sync --all
LOCK=("$Q/memory/a.md" "$Q1/memory/a.md"); locked "illeggibile nell'hub e in w1: il messaggio nomina l'hub" "$HUB_ERROR" "$Q1" sync
LOCK=("$Q1/memory/a.md"); locked "illeggibile solo in w1: sync in w1" "wt: cannot read $Q1/memory/a.md: Permission denied" "$Q1" sync
locked "sync --all: il repository Git di w2 ferma tutti" "wt: $Q2: memory/repo/.git is a Git repository inside a shared path" "$Q" sync --all; mv "$Q2/memory/repo" "$F/q/repo"
chmod 0 "$Q1/memory/a.md"; check "senza il repository: 20 per la sola coppia di w1" 20 "[ERROR] $Q1: cannot read $Q1/memory/a.md: Permission denied" "$Q" sync --all; chmod 755 "$Q1/memory/a.md"
expect "le altre ricevono il file dell'hub" test -f "$Q2/memory/wait-h.md" -a -f "$Q3/memory/wait-h.md"; expect "w1 resta com'era" test ! -e "$Q1/memory/wait-h.md" -a ! -e "$Q/memory/wait-w.md"
check "di nuovo leggibile: 0" 0 "All replicas hold" "$Q" sync --all; expect "arriva tutto" test -f "$Q1/memory/wait-h.md" -a -f "$Q3/memory/wait-w.md"
nohook "$Q" --detach "$Q4"; cp -p "$Q/CLAUDE.md" "$Q4/CLAUDE.md"; chmod 600 "$Q4/CLAUDE.md"
check "worktree nuovo, cambia solo un permesso: 10" 10 "[UNREGISTERED] $Q4: " "$Q" sync --all; expect "nomina il file" has "CLAUDE.md"
chmod --reference="$Q/CLAUDE.md" "$Q4/CLAUDE.md"; check "con lo stesso permesso: registrato" 0 "[REGISTERED] $Q4" "$Q" sync --all
# An agent that writes at a given moment, in a repository with one worktree: strace holds wt for a second after it opened
# memory/z.md, the last file of a replica, and this unison runs $F/q/before and $F/q/after around the real one, once each.
B="$REAL/f8/q/solo"; B1="$REAL/f8/q/solo-w"; mkdir -p "$B/memory"; git init -q -b master "$B"; git -C "$B" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
cat > "$F/q/bin/unison" <<EOF
#!/bin/sh
once() { [ ! -f "$REAL/f8/q/\$1" ] || { mv "$REAL/f8/q/\$1" "$REAL/f8/q/now"; . "$REAL/f8/q/now"; }; }
once before; /usr/bin/unison "\$@"; code=\$?; once after
exit \$code
EOF
chmod +x "$F/q/bin/unison"; WTX=("PATH=$F/q/bin:$DEF")
text > "$B/memory/b.md"; echo z > "$B/memory/z.md"; check "init" 0 "Initialized wt" "$B" init; nohook "$B" --detach "$B1"; check "sync --all" 0 "[REGISTERED]" "$B" sync --all
text 1=edited > "$B/memory/b.md"; text > "$F/q/text"; echo "cat '$F/q/text' > '$B/memory/b.md'" > "$F/q/before"; echo "echo late > '$B/memory/late.md'" > "$F/q/after"
check "un agente annulla la sua modifica prima di Unison, poi scrive un altro file" 0 "after 2 passes" "$B" sync --all
check "wt log nomina solo il secondo" 0 "  created: memory/late.md" "$B" log; expect "e non il primo" hasnt "updated: memory/b.md"
# The same with four pairs, while the first one runs: a change, a deletion and a temporary file that go away.
for f in "$Q" "$Q1" "$Q3"; do
  news; cat "$f/CLAUDE.md" > "$F/q/text"; echo edited > "$f/CLAUDE.md"; mv "$f/memory/run.sh" "$F/q/run.sh"; echo t > "$f/memory/x.tmp"; echo "${f##*/}" > "$Q/memory/n.md"
  echo "cat '$F/q/text' > '$f/CLAUDE.md'; mv '$F/q/run.sh' '$f/memory/run.sh'; rm '$f/memory/x.tmp'" > "$F/q/before"
  check "un agente annulla tre modifiche in ${f##*/}" 0 "after 1 pass" "$Q" sync --all; news
  expect "wt log nomina solo il file trasferito, per ogni coppia" times 4 "  updated: memory/n.md"; expect "e nient'altro" test "$(grep -c '^  ' "$V/out")" = 4
done
if command -v strace >/dev/null && command -v fuser >/dev/null; then
  # slow <replica> <label> <exit> <text> <dir> <args of wt...>
  slow() { local file=$1/memory/z.md; shift; run "$1" "$2" "$3" "$4" strace -f -qq -o /dev/null -P "$file" -e trace=openat -e inject=openat:delay_exit=1s wt "${@:5}"; }
  # agent <replica>: writes $F/late in the b.md of the hub as soon as a process has the z.md of the replica open.
  agent() { for _ in $(seq 500); do fuser -s "$1/memory/z.md" 2>/dev/null && break; done; cat "$F/late" > "$B/memory/b.md"; }
  text 9=worktree > "$B1/memory/b.md"; text 1=agent > "$F/late"; agent "$B1" &
  slow "$B1" "un agente scrive nell'hub mentre wt legge il worktree, poi un merge" 0 "[OK]" "$B1" sync; wait $!
  text 1=agent 9=worktree > "$F/want"; expect "le due modifiche nei due lati" sh -c "cmp '$F/want' '$B/memory/b.md' && cmp '$F/want' '$B1/memory/b.md'"
  origin() { awk -v line="$1" '/^\[SAVED\]/ { who = $0 } $0 == line { print who }' "$V/out" | grep -qF -- " $2"; }
  check "log memory/b.md" 0 "+agent" "$B" log memory/b.md; expect "la modifica dell'agente ha una versione dell'hub" origin +agent "main worktree"; expect "quella del worktree la sua" origin +worktree "$B1"
  echo ": > '$F/q/ended'" > "$F/q/after"; text 1=agent 5=later 9=worktree > "$F/late"; { for _ in $(seq 3000); do [ -e "$F/q/ended" ] && break; sleep 0.01; done; agent "$B"; } &
  slow "$B" "un file cambia mentre wt confronta le repliche: 11" 11 "wt: a replica changed while wt compared the replicas: not converged: memory/b.md" "$B" sync --all; wait $!
  check "la sync dopo: 0" 0 "All replicas hold" "$B" sync --all; expect "il cambio arriva" same "$F/late" "$B1/memory/b.md"
else
  echo "info  strace o fuser manca: un agente che scrive mentre wt legge non provato"
fi
WTX=()

section "Z. HOME e ~/.unison"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$F/home")"
expect "~/.unison non cambiato" test "$UNISON_BEFORE" = "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

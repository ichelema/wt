#!/usr/bin/env bash
# Verify of the phase 6 batches on the installed gem. Batch 6a (ICH-778, ICH-781): the hooks of
# Claude Code `wt hook session-start` and `wt hook pre-tool-use`, `wt hooks install [--local]` and the
# hook checks of `wt doctor`. Batch 6b (ICH-779): `wt hook stop`. Real Claude Code is not driven
# here: see section 9 of SKILL.md.
# Usage: fase6.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 9 of SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
F="$V/f6"
mkdir -p "$F/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0
UNISON_BEFORE=$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)
USER_SETTINGS_BEFORE=$(sha256sum "$HOME/.claude/settings.json" 2>/dev/null || echo none)

# WTHOME, WTPATH and the array WTX (extra NAME=value) change the environment of one command.
WTX=()
wtenv() {
  env -i HOME="${WTHOME:-$F/home}" PATH="${WTPATH:-$DEF}" GEM_HOME="$V/gh" GEM_PATH="$V/gh" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "${WTX[@]}" "$@"
}
ko() { echo "KO  $1"; sed "s|$REAL/||g; s/^/    out| /" "$V/out" | head -14; sed "s|$REAL/||g; s/^/    err| /" "$V/err" | head -14; }
# run <label> <exit> <text expected in stdout or stderr, or ''> <dir> <command...>; stdin from $V/in.
run() {
  local label=$1 want=$2 needle=$3 dir=$4; shift 4
  ( cd "$dir" && wtenv "$@" ) <"$V/in" >"$V/out" 2>"$V/err"
  local code=$?
  N=$((N + 1))
  if [ "$code" = "$want" ] && { [ -z "$needle" ] || grep -qF -- "$needle" "$V/out" "$V/err"; } && ! grep -qE "\.rb:[0-9]+:in " "$V/err"; then
    OKN=$((OKN + 1)); echo "ok  $label (exit=$code)"
  else
    ko "$label: exit=$code, atteso $want con «$needle»"
  fi
}
check() { local label=$1 want=$2 needle=$3 dir=$4; shift 4; : >"$V/in"; run "$label" "$want" "$needle" "$dir" wt "$@"; }
expect() { local label=$1; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then OKN=$((OKN + 1)); echo "ok  $label"; else echo "KO  $label"; fi; }
quiet() { expect "$1: nessun output" test ! -s "$V/out" -a ! -s "$V/err"; }
newrepo() { git init -q -b master "$1"; git -C "$1" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init; }
section() { echo; echo "=== $*"; }
nohook() { git -C "$1" -c core.hooksPath=/dev/null worktree add -q "${@:2}"; }
# The JSON of a hook, as Claude Code writes it. An empty cwd leaves the key out.
bash_json() {
  "$RB/ruby" -rjson -e 'h = {"session_id" => "v", "hook_event_name" => "PreToolUse", "tool_name" => "Bash",
    "tool_input" => {"command" => ARGV[0]}}; h["cwd"] = ARGV[1] unless ARGV[1].empty?; puts JSON.generate(h)' "$1" "$2" >"$V/in"
}
start_json() {
  "$RB/ruby" -rjson -e 'h = {"session_id" => "v", "hook_event_name" => "SessionStart", "source" => "startup"};
    h["cwd"] = ARGV[0] unless ARGV[0].empty?; puts JSON.generate(h)' "$1" >"$V/in"
}
# pre <label> <exit> <needle> <process dir> <cwd of the JSON> <command of the Bash tool>
pre() { bash_json "$6" "$5"; run "$1" "$2" "$3" "$4" wt hook pre-tool-use; }
start() { start_json "$5"; run "$1" "$2" "$3" "$4" wt hook session-start; }
# stop <label> <exit> <needle> <process dir> <cwd of the JSON> <session_id> [stop_hook_active]; an empty session leaves it out.
stop_json() {
  "$RB/ruby" -rjson -e 'h = {"hook_event_name" => "Stop", "stop_hook_active" => ARGV[2] == "true", "last_assistant_message" => "done"};
    h["session_id"] = ARGV[1] unless ARGV[1].empty?; h["cwd"] = ARGV[0] unless ARGV[0].empty?; puts JSON.generate(h)' "$1" "$2" "${3:-false}" >"$V/in"
}
stop() { stop_json "$5" "$6" "$7"; run "$1" "$2" "$3" "$4" wt hook stop; }
# The stdout of Stop is one line of JSON with systemMessage.
sysmsg() { "$RB/ruby" -rjson -e 'l = STDIN.read.lines; exit(l.size == 1 && JSON.parse(l[0]).keys == ["systemMessage"] ? 0 : 1)' <"$V/out"; }
# Settings file helpers: the commands of the three hooks, and a fingerprint (bytes, inode, mtime).
hooks_of() { "$RB/ruby" -rjson -e 'h = JSON.parse(File.read(ARGV[0]))["hooks"]; puts %w[SessionStart PreToolUse Stop].map { |e| (h[e] || []).flat_map { |g| (g["hooks"] || []).map { "#{g["matcher"]}>#{_1["command"]}" } }.join(",") }.join(" ; ")' "$1"; }
print() { stat -c '%i %Y %a' "$1"; sha256sum <"$1"; }
removed() { local d=$1; shift; mkdir -p "$d"; run "$@"; }

: >"$V/in"
R="$F/repo"; W="$R/.claude/worktrees"
newrepo "$R"; mkdir -p "$R/memory"; echo "# hub" > "$R/CLAUDE.md"; echo a > "$R/memory/a.md"

section "A. CLI di wt hooks e wt hook"
check "help elenca hooks install" 0 "hooks install [--local]" "$V/cwd" help
expect "help non elenca hook" sh -c "! grep -qE '^  hook ' '$V/out'"
check "help hooks: limiti noti" 0 "Known limits" "$V/cwd" help hooks
expect "help hooks: Stop ferma una volta per sessione" grep -qF "stops it once for each session and each new conflict" "$V/out"
check "hooks --help" 0 "Usage: wt hooks install [--local]" "$V/cwd" hooks --help
check "hooks senza sottocomando: 64" 64 "missing subcommand 'install'" "$V/cwd" hooks
check "hooks bogus: 64" 64 "unknown subcommand 'bogus'" "$V/cwd" hooks bogus
check "hooks install extra: 64" 64 "unexpected argument 'extra'" "$V/cwd" hooks install extra
check "hooks install --bogus: 64" 64 "invalid option: --bogus" "$V/cwd" hooks install --bogus
check "hooks install --json: 64" 64 "invalid option: --json" "$V/cwd" hooks install --json
check "hooks install --loc (abbreviazione): 64" 64 "invalid option: --loc" "$V/cwd" hooks install --loc
check "hook senza evento: 64" 64 "missing hook event" "$V/cwd" hook
check "hook stop extra: 64" 64 "unexpected argument 'extra'" "$V/cwd" hook stop extra
expect "uso con stop" grep -qF "Usage: wt hook <session-start|pre-tool-use|stop>" "$V/err"
check "hook bogus: 64" 64 "unknown hook event 'bogus'" "$V/cwd" hook bogus
check "hook pre-tool-use extra: 64" 64 "unexpected argument 'extra'" "$V/cwd" hook pre-tool-use extra
check "hook --help: 64, comando interno" 64 "unknown hook event '--help'" "$V/cwd" hook --help

section "B. wt hooks install nel file globale (T36)"
G="$F/home/.claude/settings.json"
check "install fuori da Git, HOME senza .claude: 0" 0 "Wrote $F/home/.claude/settings.json" "$V/cwd" hooks install
expect "tre righe added" test "$(grep -c ': added$' "$V/out")" = 3
expect "i tre hook nel file" test "$(hooks_of "$G")" = ">wt hook session-start ; Bash>wt hook pre-tool-use ; >wt hook stop"
expect "permessi del file nuovo: 0666 meno umask" test "$(stat -c %a "$G")" = "$(printf '%o' $((0666 & ~$(umask))))"
expect "nessun onFailure e nessun percorso" sh -c "! grep -qE 'onFailure|/wt' '$G'"
P1=$(print "$G")
check "install ripetuto: niente da scrivere" 0 "already runs the hooks of wt: nothing to write" "$V/cwd" hooks install
expect "tre righe already present" test "$(grep -c ': already present$' "$V/out")" = 3
expect "file identico (inode, mtime, byte)" test "$(print "$G")" = "$P1"
cat > "$G" <<'EOF'
{
  "model": "x",
  "hooks": {
    "SessionStart": [{"hooks": [{"type": "command", "command": "~/.claude/hooks/kitty-status.sh"}]}],
    "PreToolUse": [{"matcher": "AskUserQuestion", "hooks": [{"type": "command", "command": "~/q.sh question"}]}],
    "Stop": [{"hooks": [{"type": "command", "command": "~/s.sh done"}]}],
    "Notification": [{"matcher": "permission_prompt", "hooks": [{"type": "command", "command": "~/n.sh"}]}]
  },
  "permissions": {"allow": ["Bash(ls:*)"]}
}
EOF
chmod 600 "$G"
check "install su un file dell'utente: 0" 0 "Wrote" "$V/cwd" hooks install
expect "hook dell'utente conservati e quelli di wt in fondo" test "$(hooks_of "$G")" = ">~/.claude/hooks/kitty-status.sh,>wt hook session-start ; AskUserQuestion>~/q.sh question,Bash>wt hook pre-tool-use ; >~/s.sh done,>wt hook stop"
expect "altre chiavi conservate" "$RB/ruby" -rjson -e 'd = JSON.parse(File.read(ARGV[0])); exit(d["model"] == "x" && d["permissions"] == {"allow" => ["Bash(ls:*)"]} && d["hooks"]["Notification"][0]["matcher"] == "permission_prompt")' "$G"
expect "permessi conservati (600)" test "$(stat -c %a "$G")" = 600
expect "nessun file temporaneo nella cartella" test "$(LC_ALL=C ls -A "$F/home/.claude")" = settings.json
WTX=(CLAUDE_CONFIG_DIR="$F/cfg")
check "CLAUDE_CONFIG_DIR: scrive lì" 0 "Wrote $F/cfg/settings.json" "$V/cwd" hooks install
expect "CLAUDE_CONFIG_DIR: i tre hook" test "$(hooks_of "$F/cfg/settings.json")" = ">wt hook session-start ; Bash>wt hook pre-tool-use ; >wt hook stop"
WTX=(CLAUDE_CONFIG_DIR=rel)
check "CLAUDE_CONFIG_DIR relativa: 20" 20 "CLAUDE_CONFIG_DIR is not an absolute path: rel" "$V/cwd" hooks install
WTX=()
WTHOME=rel check "HOME relativa: 20" 20 "HOME is not an absolute path: rel" "$V/cwd" hooks install
BAD="$F/bad/.claude/settings.json"; mkdir -p "$(dirname "$BAD")"
for content in '{"hooks": ' '[]' '{"hooks": []}' '{"hooks": {"Stop": {}}}' '{"a": 1, "a": 2}' ''; do
  printf '%s' "$content" > "$BAD"; B1=$(print "$BAD")
  WTHOME="$F/bad" check "file non valido «$content»: 20" 20 "wt: $BAD" "$V/cwd" hooks install
  expect "file non valido «$content»: identico" test "$(print "$BAD")" = "$B1"
done
printf '\xef\xbb\xbf{}' > "$BAD"
WTHOME="$F/bad" check "file con BOM: 20" 20 "is not valid JSON" "$V/cwd" hooks install
printf '{"n": 1E400}' > "$BAD"
WTHOME="$F/bad" check "numero non riscrivibile: 20" 20 "cannot write $BAD" "$V/cwd" hooks install
expect "nessun temporaneo dopo il rifiuto" test "$(LC_ALL=C ls -A "$F/bad/.claude")" = settings.json
mkdir -p "$F/dots" "$F/link/.claude"; echo '{"x": 1}' > "$F/dots/settings.json"
ln -s "$F/dots/settings.json" "$F/link/.claude/settings.json"
WTHOME="$F/link" check "link simbolico: scrive nel bersaglio" 0 "Wrote $F/link/.claude/settings.json" "$V/cwd" hooks install
expect "il link resta un link" test -L "$F/link/.claude/settings.json"
expect "il bersaglio ha i tre hook" test "$(hooks_of "$F/dots/settings.json")" = ">wt hook session-start ; Bash>wt hook pre-tool-use ; >wt hook stop"
mkdir -p "$F/dangling/.claude"; ln -s "$F/missing.json" "$F/dangling/.claude/settings.json"
WTHOME="$F/dangling" check "link pendente: 20" 20 "is a symbolic link to a missing file" "$V/cwd" hooks install
expect "link pendente: nessun file creato" test ! -e "$F/missing.json"
chmod 444 "$G"
check "file in sola lettura con gli hook già presenti: 0" 0 "nothing to write" "$V/cwd" hooks install
mkdir -p "$F/ro/.claude"; echo '{}' > "$F/ro/.claude/settings.json"; chmod 444 "$F/ro/.claude/settings.json"
WTHOME="$F/ro" check "file in sola lettura da scrivere: 20" 20 "is not writable" "$V/cwd" hooks install
chmod 600 "$G"

section "C. wt hooks install --local"
L="$F/local"; newrepo "$L"; nohook "$L" --detach "$F/local-wt"
S0=$(git -C "$L" status --porcelain)
check "--local dal main" 0 "Wrote $REAL/f6/local/.claude/settings.local.json" "$L" hooks install --local
expect "--local: riga in info/exclude" grep -qxF "/.claude/settings.local.json" "$L/.git/info/exclude"
expect "--local: output della riga" grep -qF "Added /.claude/settings.local.json to $REAL/f6/local/.git/info/exclude" "$V/out"
expect "--local: git status del main invariato" test "$(git -C "$L" status --porcelain)" = "$S0"
expect "--local: i tre hook" test "$(hooks_of "$L/.claude/settings.local.json")" = ">wt hook session-start ; Bash>wt hook pre-tool-use ; >wt hook stop"
P2=$(print "$L/.claude/settings.local.json")
check "--local da un worktree secondario: il file del main" 0 "$REAL/f6/local/.claude/settings.local.json already runs the hooks of wt" "$F/local-wt" hooks install --local
expect "--local da un worktree: nessun file nel worktree" test ! -e "$F/local-wt/.claude"
expect "--local ripetuto: file identico" test "$(print "$L/.claude/settings.local.json")" = "$P2"
expect "--local ripetuto: una sola riga in info/exclude" test "$(grep -cxF /.claude/settings.local.json "$L/.git/info/exclude")" = 1
check "--local fuori da Git: 20" 20 "not a Git repository" "$V/cwd" hooks install --local
T="$F/tracked"; newrepo "$T"; mkdir -p "$T/.claude"; echo '{}' > "$T/.claude/settings.local.json"
# -f: the global excludes file of the user (Claude Code writes **/.claude/settings.local.json there)
# applies also with GIT_CONFIG_GLOBAL=/dev/null.
git -C "$T" add -f .claude/settings.local.json; git -C "$T" -c user.name=v -c user.email=v@e commit -q -m s
check "--local con il file tracciato: lo dice" 0 "Git tracks $REAL/f6/tracked/.claude/settings.local.json" "$T" hooks install --local
expect "--local con il file tracciato: nessuna riga" sh -c "! grep -qF settings.local.json '$T/.git/info/exclude'"
I="$F/ignored"; newrepo "$I"; echo ".claude/settings.local.json" > "$I/.gitignore"
check "--local con il file già ignorato: nessuna riga" 0 "Wrote" "$I" hooks install --local
expect "--local ignorato: info/exclude senza la riga" sh -c "! grep -qF settings.local.json '$I/.git/info/exclude'"
removed "$F/gone1" "--local da una directory cancellata: 20" 20 "cannot read the current directory" "$F/gone1" sh -c 'rmdir "$PWD" && exec wt hooks install --local'
WTHOME="$F/home-gone" removed "$F/gone2" "globale da una directory cancellata: 0" 0 "Wrote $F/home-gone/.claude/settings.json" "$F/gone2" sh -c 'rmdir "$PWD" && exec wt hooks install'

section "D. wt doctor: hook di Claude Code e wt nel PATH"
D="$F/doc"; newrepo "$D"; check "init per doctor" 0 "Initialized wt" "$D" init
WTHOME="$F/empty-home" check "doctor senza hook: warning e 0" 0 "claude hooks: missing SessionStart, PreToolUse, Stop: run 'wt hooks install'" "$D" doctor
expect "doctor senza hook: stato warning" grep -qE '^warning +claude hooks: missing' "$V/out"
check "doctor con gli hook globali: ok" 0 "claude hooks: SessionStart, PreToolUse, Stop in $F/home/.claude/settings.json" "$D" doctor
expect "doctor con gli hook globali: stato ok" grep -qE '^ok +claude hooks: ' "$V/out"
expect "doctor: wt nel PATH ok" grep -qE "^ok +wt: $V/bin/wt, version " "$V/out"
WTHOME="$F/empty-home" check "--local per doctor" 0 "Wrote" "$D" hooks install --local
WTHOME="$F/empty-home" check "doctor con gli hook solo locali: nota sui worktree" 0 "a session started in a linked worktree may not read $REAL/f6/doc/.claude/settings.local.json" "$D" doctor
mkdir -p "$F/fakebin"; printf '#!/bin/sh\necho "error: unrecognized subcommand" >&2\nexit 2\n' > "$F/fakebin/wt"; chmod 755 "$F/fakebin/wt"
WTPATH="$F/fakebin:$DEF" run "doctor con un altro wt prima nel PATH: warning" 0 "$F/fakebin/wt is not wt" "$D" "$V/bin/wt" doctor
WTPATH="$RB:/usr/bin" run "doctor senza wt nel PATH: warning" 0 "wt is not in the PATH" "$D" "$V/bin/wt" doctor
mkdir -p "$F/empty-home/.claude"; printf 'not json' > "$F/empty-home/.claude/settings.json"
D1=$(print "$D/.claude/settings.local.json"); E1=$(print "$D/.git/info/exclude")
WTHOME="$F/empty-home" check "doctor con il file globale non valido: warning" 0 "is not valid JSON" "$D" doctor
expect "doctor non scrive il file locale" test "$(print "$D/.claude/settings.local.json")" = "$D1"
expect "doctor non scrive info/exclude" test "$(print "$D/.git/info/exclude")" = "$E1"
check "doctor --json: i due controlli" 0 '"name":"claude hooks"' "$D" doctor --json
expect "doctor --json: controllo wt" grep -qF '"name":"wt"' "$V/out"

section "E. wt hook pre-tool-use (T28, T23, D9)"
check "init" 0 "Initialized wt" "$R" init
nohook "$R" --detach "$W/a"; nohook "$R" --detach "$W/b"; nohook "$R" --detach "$W/c"
check "sync --all registra tre worktree" 0 "All replicas hold the same files" "$R" sync --all
pre "comando che non è una rimozione: 0" 0 "" "$R" "$R" "git worktree list"; quiet "git worktree list"
pre "git worktree add: 0" 0 "" "$R" "$R" "git worktree add x"; quiet "git worktree add"
pre "git worktree rem (Git lo rifiuta): 0" 0 "" "$R" "$R" "git worktree rem x"; quiet "git worktree rem"
echo "nota del worktree a" > "$W/a/memory/a.md"
pre "T28 senza conflitto: 0" 0 "" "$R" "$R" "git -C \"$R\" worktree remove \"$W/a\""; quiet "T28 senza conflitto"
expect "T28: la modifica è nell'hub prima della rimozione" test "$(cat "$R/memory/a.md")" = "nota del worktree a"
expect "T28: git worktree remove riesce dopo l'hook" git -C "$R" worktree remove "$W/a"
expect "T28: la modifica resta nell'hub" test "$(cat "$R/memory/a.md")" = "nota del worktree a"
echo "hub" > "$R/CLAUDE.md"; echo "worktree b" > "$W/b/CLAUDE.md"
pre "D9: conflitto in b, rimozione di c: 2" 2 "wt: blocked this command: 'wt sync --all' exited with 10 in $REAL/f6/repo" "$R" "$R" "git worktree remove $W/c"
expect "stderr: riga Next con wt conflicts" grep -qF "'wt conflicts' lists the open conflicts" "$V/err"
expect "stderr: non rimuovere in un altro modo" grep -qF "Do not remove the worktree in another way" "$V/err"
expect "stderr: il conflitto e l'azione" grep -qF "action: wt resolve CLAUDE.md --worktree $REAL/f6/repo/.claude/worktrees/b --manual" "$V/err"
expect "stdout vuoto" test ! -s "$V/out"
expect "il worktree c resta" test -d "$W/c"
pre "catena con &&: 2" 2 "exited with 10" "$R" "$R" "ls && git worktree remove $W/c"
pre "bash -c: 2" 2 "exited with 10" "$R" "$R" "bash -c 'git worktree remove $W/c'"
pre "git -c a=b: 2" 2 "exited with 10" "$R" "$R" "git -c core.x=1 worktree remove $W/c"
pre "git --git-dir=: 2" 2 "exited with 10" "$R" "$R" "git --git-dir=$R/.git worktree remove $W/c"
pre "a capo con backslash: 2" 2 "exited with 10" "$R" "$R" "git worktree \\
remove $W/c"
pre "parole fra virgolette: 2" 2 "exited with 10" "$R" "$R" "git \"worktree\" 'remove' $W/c"
pre "ciclo for: 2" 2 "exited with 10" "$R" "$R" "for w in $W/*; do git worktree remove \"\$w\"; done"
pre "falso positivo accettato (echo): 2" 2 "exited with 10" "$R" "$R" "echo 'git worktree remove'"
printf 'not json "command":"git worktree remove %s"' "$W/c" > "$V/in"
run "stdin non JSON con una rimozione: 2" 2 "exited with 10" "$R" wt hook pre-tool-use
printf '{"tool_name":"Write","tool_input":{"file_path":"x","content":"git worktree remove x"},"cwd":"%s"}' "$R" > "$V/in"
run "JSON di un tool Write: 0" 0 "" "$R" wt hook pre-tool-use; quiet "tool Write"
: > "$V/in"; run "stdin vuoto: 0" 0 "" "$R" wt hook pre-tool-use; quiet "stdin vuoto"
WTPATH="$V/bin:$RB" pre "git fuori dal PATH e rimozione: 2" 2 "could not synchronize the shared files before 'git worktree remove': git: command not found" "$R" "$R" "git worktree remove x"
WTPATH="$V/bin:$RB" pre "git fuori dal PATH e altro comando: 0" 0 "" "$R" "$R" "ls"
pre "cwd fuori da Git: 0" 0 "" "$R" "$V/cwd" "git worktree remove x"; quiet "cwd fuori da Git"
NI="$F/noinit"; newrepo "$NI"
pre "repository senza wt init: 0" 0 "" "$NI" "$NI" "git worktree remove x"; quiet "senza wt init"
expect "senza wt init: nessuna .git/unison" test ! -e "$NI/.git/unison"
pre "cwd inesistente: vale la directory del processo" 2 "exited with 10" "$R" "$F/nowhere" "git worktree remove x"
WTX=(CLAUDE_PROJECT_DIR="$R")
pre "cwd inesistente: vale CLAUDE_PROJECT_DIR" 2 "exited with 10 in $REAL/f6/repo" "$V/cwd" "$F/nowhere" "git worktree remove x"
WTX=()

section "F. wt hook session-start (T23)"
start "conflitto all'avvio: 0 con il report su stdout" 0 "wt: 'wt sync --all' exited with 10 in $REAL/f6/repo at the start of the session." "$R" "$R"
expect "stdout: il conflitto" grep -qF "[CONFLICT] .claude/worktrees/b: CLAUDE.md" "$V/out"
expect "stderr vuoto" test ! -s "$V/err"
C2="$F/clean"; newrepo "$C2"; echo "# c" > "$C2/CLAUDE.md"
check "init clean" 0 "Initialized wt" "$C2" init
nohook "$C2" --detach "$C2/.claude/worktrees/x"
check "sync registra x" 0 "[REGISTERED]" "$C2" sync --all
echo "nuovo" > "$C2/.claude/worktrees/x/CLAUDE.md"
start "sync riuscita: 0" 0 "" "$C2" "$C2"; quiet "sync riuscita"
expect "sync riuscita: il worktree registrato e la modifica nell'hub" test "$(cat "$C2/CLAUDE.md")" = "nuovo"
printf 'garbage' > "$V/in"; run "stdin non JSON: usa la directory del processo" 0 "exited with 10" "$R" wt hook session-start
WTPATH="$V/bin:$RB" start "git fuori dal PATH: 0 con l'errore su stdout" 0 "the session-start hook could not synchronize the shared files" "$R" "$R"
start "fuori da Git: 0" 0 "" "$V/cwd" "$V/cwd"; quiet "session-start fuori da Git"

section "G. Senza locale e percorsi ostili"
U="$F/café ñ"; newrepo "$U"; echo "# u" > "$U/CLAUDE.md"
check "init non ASCII" 0 "Initialized wt" "$U" init
nohook "$U" --detach "$U/.claude/worktrees/wörk"
check "sync non ASCII" 0 "[REGISTERED]" "$U" sync --all
echo "u1" > "$U/CLAUDE.md"; echo "u2" > "$U/.claude/worktrees/wörk/CLAUDE.md"
pre "non ASCII con conflitto: 2" 2 "exited with 10 in $REAL/f6/café ñ" "$U" "$U" "git worktree remove x"
X="$F/$(printf 'caf\xe9')"; newrepo "$X"; echo "# x" > "$X/CLAUDE.md"
check "init nome non UTF-8" 0 "Initialized wt" "$X" init
nohook "$X" --detach "$X/.claude/worktrees/w"
check "sync registra w (nome non UTF-8)" 0 "[REGISTERED]" "$X" sync --all
echo "dal worktree" > "$X/.claude/worktrees/w/CLAUDE.md"
# JSON cannot carry the name: the command names the worktree by a relative path, and cwd is missing.
pre "nome non UTF-8 senza cwd nel JSON: sync dalla directory del processo" 0 "" "$X" "" "git worktree remove .claude/worktrees/w"; quiet "nome non UTF-8"
expect "nome non UTF-8: la modifica è nell'hub" test "$(cat "$X/CLAUDE.md")" = "dal worktree"
echo "di nuovo" > "$C2/.claude/worktrees/x/CLAUDE.md"
bash_json "git worktree remove x" "$C2"
removed "$F/gone3" "directory del processo cancellata, cwd valido: 0" 0 "" "$F/gone3" sh -c 'rmdir "$PWD" && exec wt hook pre-tool-use'
expect "directory cancellata: la modifica è nell'hub" test "$(cat "$C2/CLAUDE.md")" = "di nuovo"
echo "con GIT_DIR" > "$C2/.claude/worktrees/x/CLAUDE.md"
WTX=(GIT_DIR="$R/.git")
pre "GIT_DIR di un altro repository: sync del repository del cwd" 0 "" "$C2" "$C2" "git worktree remove x"
WTX=()
expect "GIT_DIR: la modifica è nell'hub del cwd" test "$(cat "$C2/CLAUDE.md")" = "con GIT_DIR"
SUB="$F/super"; newrepo "$SUB"; newrepo "$F/subsrc"
git -C "$SUB" -c protocol.file.allow=always submodule -q add "$F/subsrc" sub 2>/dev/null
check "init superproject" 0 "Initialized wt" "$SUB" init
pre "cwd in un submodule senza wt init: 0" 0 "" "$SUB/sub" "$SUB/sub" "git worktree remove x"; quiet "submodule"

section "I. wt hook stop (T37)"
# The repository of E: CLAUDE.md in conflict between the hub and b; c without conflict.
stop "T37: prima fine turno della sessione s1 nel main: 2" 2 "that this session was not told about ('wt sync --all' exited with 10 in $REAL/f6/repo)" "$R" "$R" s1
expect "stderr: il conflitto, l'id e l'azione" grep -qF "action: wt resolve CLAUDE.md --worktree $REAL/f6/repo/.claude/worktrees/b --manual" "$V/err"
expect "stderr: id del conflitto" grep -qE '^  id: c-[0-9a-f]{8}$' "$V/err"
expect "stderr: wt conflicts" grep -qF "'wt conflicts' lists the open conflicts" "$V/err"
expect "stdout vuoto" test ! -s "$V/out"
stop "T37: seconda fine turno di s1: 0 con il promemoria" 0 "wt: 1 open entry in the shared files: CLAUDE.md in .claude/worktrees/b" "$R" "$R" s1
expect "promemoria: una riga JSON con systemMessage" sysmsg
expect "promemoria: stderr vuoto" test ! -s "$V/err"
stop "stop_hook_active con la voce già notificata: 0" 0 "systemMessage" "$R" "$R" s1 true
stop "sessione s2 nel worktree c, conflitto in b: 0" 0 "" "$R" "$W/c" s2; quiet "perimetro di c"
stop "sessione s3 nel worktree b: 2" 2 "[CONFLICT] .claude/worktrees/b: CLAUDE.md" "$R" "$W/b" s3
stop "sessione s4 nel main: 2 una volta" 2 "exited with 10" "$R" "$R" s4
expect "registro: s1, s3 e s4" test "$("$RB/ruby" -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["notified"].map { _1["session"] }.sort.join(",")' "$R/.git/unison/state/notified.json")" = "s1,s3,s4"
stop "senza session_id: 0 con il promemoria" 0 "systemMessage" "$R" "$R" ""
printf 'garbage' > "$V/in"; run "stdin non JSON: 0 con il promemoria" 0 "systemMessage" "$R" wt hook stop
expect "stdin non JSON: nessun 2" test ! -s "$V/err"
stop "fuori da Git: 0" 0 "" "$V/cwd" "$V/cwd" s1; quiet "stop fuori da Git"
stop "senza wt init: 0" 0 "" "$NI" "$NI" s1; quiet "stop senza wt init"
expect "stop senza wt init: nessuna .git/unison" test ! -e "$NI/.git/unison"
echo "dal worktree x" > "$C2/.claude/worktrees/x/CLAUDE.md"
stop "sync riuscita senza conflitti: 0" 0 "" "$C2" "$C2" s1; quiet "stop senza conflitti"
expect "stop: la modifica del worktree è nell'hub" test "$(cat "$C2/CLAUDE.md")" = "dal worktree x"
stop "non ASCII con conflitto: 2" 2 "exited with 10 in $REAL/f6/café ñ" "$U" "$U" s1
echo "x hub" > "$X/CLAUDE.md"; echo "x worktree" > "$X/.claude/worktrees/w/CLAUDE.md"
stop "nome non UTF-8 senza cwd: 2 dalla directory del processo" 2 "[CONFLICT] .claude/worktrees/w: CLAUDE.md" "$X" "" s1
stop "nome non UTF-8, seconda volta: 0" 0 "systemMessage" "$X" "" s1
expect "nome non UTF-8: promemoria JSON valido" sysmsg
echo "stop dopo rmdir" > "$C2/.claude/worktrees/x/CLAUDE.md"
stop_json "$C2" s1
removed "$F/gone4" "stop con la directory del processo cancellata e cwd valido: 0" 0 "" "$F/gone4" sh -c 'rmdir "$PWD" && exec wt hook stop'
expect "directory cancellata: la modifica è nell'hub" test "$(cat "$C2/CLAUDE.md")" = "stop dopo rmdir"
echo "stop con GIT_DIR" > "$C2/.claude/worktrees/x/CLAUDE.md"
WTX=(GIT_DIR="$R/.git")
stop "GIT_DIR di un altro repository: sync del repository del cwd" 0 "" "$C2" "$C2" s1; quiet "stop con GIT_DIR"
WTX=()
expect "GIT_DIR: la modifica è nell'hub del cwd" test "$(cat "$C2/CLAUDE.md")" = "stop con GIT_DIR"
stop "cwd in un submodule senza wt init: 0" 0 "" "$SUB/sub" "$SUB/sub" s1; quiet "stop nel submodule"

section "H. Costo di avvio dell'hook"
bash_json "git status" "$R"
ms() { local s e; s=$(date +%s%N); ( cd "$R" && wtenv "$@" ) <"$V/in" >/dev/null 2>&1; e=$(date +%s%N); echo $(((e - s) / 1000000)); }
med() { sort -n | sed -n 4p; }
HOOK_MS=$(for i in 1 2 3 4 5 6 7; do ms wt hook pre-tool-use; done | med)
VERSION_MS=$(for i in 1 2 3 4 5 6 7; do ms wt version; done | med)
echo "info  mediana di 7: wt hook pre-tool-use (non rimozione) ${HOOK_MS} ms, wt version ${VERSION_MS} ms"
expect "l'hook senza rimozione costa meno di wt version" test "$HOOK_MS" -lt "$VERSION_MS"

section "Z. Ambiente dell'utente intatto"
expect "~/.unison invariato" test "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)" = "$UNISON_BEFORE"
expect "~/.claude/settings.json dell'utente invariato" test "$(sha256sum "$HOME/.claude/settings.json" 2>/dev/null || echo none)" = "$USER_SETTINGS_BEFORE"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

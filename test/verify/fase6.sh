#!/usr/bin/env bash
# Verify of the phase 6 batches on the installed gem. Batch 6a (ICH-778, ICH-781): the hooks of
# Claude Code `wt hook session-start` and `wt hook pre-tool-use`, `wt hooks install [--local]` and the
# hook checks of `wt doctor`. Batch 6b (ICH-779): `wt hook stop`. Batch 6c (ICH-732, ICH-723): a
# moved worktree or a lost registry stays in recovery, and D14 compares the permissions with the
# mask of Unison. Batch 6d (ICH-738, ICH-790): copies kept when a pair goes without wt remove,
# Unison not run again on a worktree that lost .git, wt remove over an inner worktree that Git lists
# elsewhere. Batch 6e (ICH-791): wt hook pre-tool-use blocks a removal while a worktree lives inside
# another one. Batch 6f (ICH-703, ICH-704): the block of wt in info/exclude, and the worktrees
# listed again under the lock by wt init. Batch 6g (ICH-782): the commands of README.md on the
# installed gem. Real Claude Code is not driven
# here: see section 9 of .claude/skills/verify/SKILL.md.
# Usage: fase6.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 9 of .claude/skills/verify/SKILL.md.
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
# Only ruby: a wt-sync installed by the user puts wt in $RB.
mkdir -p "$F/ruby-only"; ln -s "$RB/ruby" "$F/ruby-only/ruby"
WTPATH="$F/ruby-only:/usr/bin" run "doctor senza wt nel PATH: warning" 0 "wt is not in the PATH" "$D" "$V/bin/wt" doctor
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

section "J. Worktree spostato o registro perso: recovery fino a wt attach (lotto 6c, ICH-732)"
# A hub with two shared files; +1 a worktree registered by wt sync --all, then a deletion in it
# that no sync propagated: a union without a base would bring memory/gone.md back.
moverepo() { newrepo "$1"; mkdir -p "$1/memory"; echo keep > "$1/memory/keep.md"; echo gone > "$1/memory/gone.md"; ( cd "$1" && wtenv wt init ) >/dev/null 2>&1; }
M="$F/move"; moverepo "$M"; nohook "$M" --detach "$F/mv-a"
check "sync --all registra il worktree" 0 "[REGISTERED] $REAL/f6/mv-a: new pair" "$M" sync --all
ID=$(cat "$M/.git/worktrees/mv-a/wt-pair-id"); rm "$F/mv-a/memory/gone.md"
git -C "$M" worktree move "$F/mv-a" "$F/mv b"
check "git worktree move, poi sync --all: 20" 20 "[ERROR] $REAL/f6/mv b: pair $ID ($REAL/f6/mv-a): its worktree moved to $REAL/f6/mv b since the last synchronization" "$M" sync --all
CMD=$(grep -o "'wt attach [^']*'" "$V/out" | head -1 | tr -d "'")
expect "sync --all: nessun [REGISTERED] né [DELETED]" sh -c "! grep -qE '^\[(REGISTERED|DELETED)\]' '$V/out'"
expect "sync --all: gone.md non torna" test ! -e "$F/mv b/memory/gone.md"
check "secondo sync --all: ancora 20" 20 "recovery needed" "$M" sync --all
expect "pairs/<id> della coppia spostata conservata" test -d "$M/.git/unison/pairs/$ID"
check "sync nel worktree spostato: 20 con [ERROR]" 20 "wt: synchronization failed" "$F/mv b" sync
expect "sync nel worktree: riga [ERROR]" grep -qF "[ERROR] $REAL/f6/mv b: pair $ID" "$V/out"
check "sync --dry-run: 20" 20 "its worktree moved to" "$M" sync --all --dry-run
check "status: 20" 20 "its worktree moved to" "$M" status
expect "status: [MISSING] della coppia vecchia, senza cancellazione" sh -c "grep -qF '(removed, prunable, moved or created again)' '$V/out' && ! grep -qF 'the next wt sync deletes it' '$V/out'"
check "status --worktree del percorso nuovo: 20" 20 "[ERROR] $REAL/f6/mv b" "$M" status --worktree "$F/mv b"
check "status --json: 20, JSON valido" 20 "" "$M" status --json
expect "status --json: un documento" "$RB/ruby" -rjson -e 'JSON.parse(File.read(ARGV[0]))' "$V/out"
check "list: 0, sola lettura" 0 "[MISSING]" "$M" list
check "remove del worktree spostato: 20" 20 "recovery needed" "$M" remove "$F/mv b"
expect "remove: worktree e gone.md come prima" sh -c "test -d '$F/mv b' && test ! -e '$F/mv b/memory/gone.md'"
pre "pre-tool-use: git worktree remove bloccata (2)" 2 "recovery needed" "$M" "$M" "git worktree remove '$F/mv b'"
expect "pre-tool-use: il worktree resta" test -d "$F/mv b"
stop "stop: 20 diventa una riga per l'utente (0)" 0 "systemMessage" "$M" "$M" j1
expect "comando stampato trovato" test -n "$CMD"
run "il comando wt attach stampato, eseguito da sh: 0" 0 "[DELETED] $REAL/f6/mv-a: pair $ID deleted (replaced by a new registration)" "$M" sh -c "$CMD"
expect "attach: pairs/<id> vecchia cancellata" test ! -e "$M/.git/unison/pairs/$ID"
expect "attach: l'unione riporta gone.md (effetto accettato)" test -e "$F/mv b/memory/gone.md"
check "dopo attach: sync --all 0" 0 "" "$M" sync --all

# The hub moves with the worktree inside it (.claude/worktrees/), then git worktree repair.
moverepo "$F/hub1"; nohook "$F/hub1" --detach "$F/hub1/.claude/worktrees/in"
check "hub: sync --all registra" 0 "[REGISTERED]" "$F/hub1" sync --all
IDH=$(cat "$F/hub1/.git/worktrees/in/wt-pair-id"); rm "$F/hub1/.claude/worktrees/in/memory/gone.md"
mv "$F/hub1" "$F/hub2"; git -C "$F/hub2" worktree repair "$F/hub2/.claude/worktrees/in" 2>/dev/null
check "hub spostato con repair: 20" 20 "pair $IDH ($REAL/f6/hub1/.claude/worktrees/in): its worktree moved to $REAL/f6/hub2/.claude/worktrees/in" "$F/hub2" sync --all
expect "hub spostato: gone.md non torna" test ! -e "$F/hub2/.claude/worktrees/in/memory/gone.md"
expect "hub spostato: pairs/<id> conservata" test -d "$F/hub2/.git/unison/pairs/$IDH"

# state/pairs.json lost: every worktree with a marker stays in recovery, also without its directory.
LR="$F/lost"; moverepo "$LR"; nohook "$LR" --detach "$F/lost-a"; nohook "$LR" --detach "$F/lost-b"
check "registro: sync --all registra due worktree" 0 "" "$LR" sync --all
IDA=$(cat "$LR/.git/worktrees/lost-a/wt-pair-id"); IDB=$(cat "$LR/.git/worktrees/lost-b/wt-pair-id")
rm "$F/lost-a/memory/gone.md" "$LR/.git/unison/state/pairs.json"; rm -r "$LR/.git/unison/pairs/$IDB"
check "registro perso: sync --all 20" 20 "[ERROR] $REAL/f6/lost-a: the marker of the worktree names pair $IDA, which the registry does not hold" "$LR" sync --all
expect "registro perso: anche il worktree senza directory della coppia" grep -qF "[ERROR] $REAL/f6/lost-b: the marker of the worktree names pair $IDB" "$V/out"
check "registro perso, secondo sync --all: 20" 20 "" "$LR" sync --all
expect "registro perso: nessun [DELETED], directory conservata, gone.md assente" sh -c "! grep -qF '[DELETED]' '$V/out' && test -d '$LR/.git/unison/pairs/$IDA' && test ! -e '$F/lost-a/memory/gone.md'"
check "registro perso: wt attach esce dal recovery" 0 "[DELETED] $REAL/f6/lost-a: pair $IDA deleted (replaced by a new registration)" "$LR" attach "$F/lost-a"

# The old path reused by git worktree add, with the real post-checkout hook of wt: the hook
# attaches the new worktree and keeps the directory of the moved one, which its marker names.
RU="$F/reuse"; moverepo "$RU"; nohook "$RU" --detach "$F/ru-a"
check "riuso: sync --all registra" 0 "" "$RU" sync --all
IDR=$(cat "$RU/.git/worktrees/ru-a/wt-pair-id")
git -C "$RU" worktree move "$F/ru-a" "$F/ru-b"
( cd "$RU" && wtenv git worktree add -q --detach "$F/ru-a" ) >"$V/out" 2>"$V/err"
expect "git worktree add con l'hook: 0, nuovo worktree registrato" sh -c "grep -qF '[REGISTERED] $REAL/f6/ru-a: new pair' '$V/err'"
expect "hook: la directory della coppia spostata resta" test -d "$RU/.git/unison/pairs/$IDR"
check "riuso: il worktree spostato resta a 20" 20 "[ERROR] $REAL/f6/ru-b: the marker of the worktree names pair $IDR, which the registry does not hold" "$RU" sync --all

# Hostile environment: no locale (env -i), a new path that is not UTF-8, GIT_DIR of another repository.
HR="$F/hostile"; moverepo "$HR"; nohook "$HR" --detach "$F/ho-a"
check "ostile: sync --all registra" 0 "" "$HR" sync --all
IDO=$(cat "$HR/.git/worktrees/ho-a/wt-pair-id"); rm "$F/ho-a/memory/gone.md"
git -C "$HR" worktree move "$F/ho-a" "$F/$(printf 'caf\xe9 mv')"
WTX=(GIT_DIR="$R/.git")
check "ostile: nome non UTF-8 senza locale e con GIT_DIR: 20" 20 "$(printf "its worktree moved to $REAL/f6/caf\xe9 mv")" "$HR" sync --all
WTX=()
expect "ostile: gone.md non torna" test ! -e "$F/$(printf 'caf\xe9 mv')/memory/gone.md"
check "ostile: --json con U+FFFD" 20 "" "$HR" sync --all --json
expect "ostile: --json valido" "$RB/ruby" -rjson -e 'JSON.parse(File.read(ARGV[0]))' "$V/out"

section "L. D14 con la maschera dei permessi di Unison (lotto 6c, ICH-723)"
PR_="$F/perm"; newrepo "$PR_"; mkdir -p "$PR_/memory/d"; echo a > "$PR_/memory/d/a.md"; echo b > "$PR_/memory/b.md"
( cd "$PR_" && wtenv wt init ) >/dev/null 2>&1
nohook "$PR_" --detach "$PR_/.claude/worktrees/g"; PG="$PR_/.claude/worktrees/g"
mkdir -p "$PG/memory/d"; echo a > "$PG/memory/d/a.md"; echo b > "$PG/memory/b.md"
chmod 2755 "$PR_/memory/d"; chmod 755 "$PG/memory/d"; chmod 4644 "$PR_/memory/b.md"; chmod 644 "$PG/memory/b.md"
expect "setgid e setuid davvero impostati nell'hub" test "$(stat -c %a "$PR_/memory/d") $(stat -c %a "$PR_/memory/b.md")" = "2755 4644"
check "status: solo setgid e setuid diversi, 0" 0 "" "$PR_" status
expect "status: nessun [UNREGISTERED]" sh -c "! grep -qF '[UNREGISTERED]' '$V/out'"
check "sync --all registra con 0" 0 "[REGISTERED] .claude/worktrees/g: new pair" "$PR_" sync --all
expect "i bit restano dove erano (Unison non li copia)" test "$(stat -c %a "$PG/memory/d") $(stat -c %a "$PG/memory/b.md")" = "755 644"
check "sync --all di nuovo: 0" 0 "" "$PR_" sync --all
nohook "$PR_" --detach "$PR_/.claude/worktrees/s"; PS="$PR_/.claude/worktrees/s"
mkdir -p "$PS/memory/d"; echo a > "$PS/memory/d/a.md"; echo b > "$PS/memory/b.md"; chmod 4644 "$PS/memory/b.md"; chmod 3755 "$PS/memory/d"
expect "sticky davvero impostato nel worktree" test "$(stat -c %a "$PS/memory/d")" = 3755
check "sticky diverso: 10 con wt attach" 10 "the permissions differ from the hub: memory/d" "$PR_" sync --all
check "status con lo sticky diverso: 10" 10 "[UNREGISTERED] .claude/worktrees/s" "$PR_" status

section "M. Copie conservate e ricontrollo prima di Unison (lotto 6d, ICH-738)"
# A hub with handoff.md, memory/x.md and memory/b.md; wt init.
keeprepo() { newrepo "$1"; mkdir -p "$1/memory"; echo handoff > "$1/handoff.md"; echo x > "$1/memory/x.md"; echo b > "$1/memory/b.md"; ( cd "$1" && wtenv wt init ) >/dev/null 2>&1; }
K="$F/keep"; keeprepo "$K"; BADN=$'caf\xe9.md'; echo bad > "$K/memory/$BADN"; KEPT="$K/.git/unison/state/kept"
nohook "$K" --detach "$F/k-a"
check "k-a registrato" 0 "[REGISTERED] $REAL/f6/k-a: new pair" "$K" sync --all
KID=$(cat "$K/.git/worktrees/k-a/wt-pair-id"); rm "$F/k-a/handoff.md" "$F/k-a/memory/x.md" "$F/k-a/memory/$BADN"
check "tre cancellazioni propagate all'hub: 0" 0 "" "$K" sync --all
expect "hub senza i tre file" sh -c 'test ! -e "$1/handoff.md" && test ! -e "$1/memory/x.md" && test ! -e "$1/memory/$2"' _ "$K" "$BADN"
expect "annotazione scritta" test -s "$K/.git/unison/pairs/$KID/hub-deletions.json"
check "sync --all senza cambi: 0" 0 "" "$K" sync --all
expect "annotazione ancora presente dopo un sync vuoto (A1)" test -s "$K/.git/unison/pairs/$KID/hub-deletions.json"
git -C "$K" worktree remove "$F/k-a"
check "git worktree remove diretto, poi sync --all: 0 con [KEPT]" 0 "[KEPT] $REAL/f6/k-a: handoff.md: deleted in the hub by the last run of its pair; copy in $REAL/f6/keep/.git/unison/state/kept/$KID/handoff.md" "$K" sync --all
expect "[DELETED] della coppia orfana" grep -qF "[DELETED] $REAL/f6/k-a: pair $KID deleted (its worktree is no longer listed by Git)" "$V/out"
expect "tre righe [KEPT]" test "$(grep -c '^\[KEPT\]' "$V/out")" = 3
expect "copia di handoff.md con il contenuto" test "$(cat "$KEPT/$KID/handoff.md")" = handoff
expect "copia del nome non UTF-8" test -f "$KEPT/$KID/memory/$BADN"
expect "pairs/<id> cancellata" test ! -e "$K/.git/unison/pairs/$KID"
expect "hub invariato: handoff.md ancora assente" test ! -e "$K/handoff.md"
check "sync --all di nuovo: 0" 0 "" "$K" sync --all
expect "nessuna riga [KEPT] la seconda volta" sh -c "! grep -qF '[KEPT]' '$V/out'"

# The same path used again: D14 registers it, the old generation is retired, and its copy is kept.
# memory/keep.md keeps memory/ from being emptied, which confirmbigdel stops.
echo keep > "$K/memory/keep.md"; nohook "$K" --detach "$F/k-b"
check "k-b registrato" 0 "[REGISTERED]" "$K" sync --all
KB=$(cat "$K/.git/worktrees/k-b/wt-pair-id"); rm "$F/k-b/memory/b.md"
check "b.md cancellato nell'hub: 0" 0 "" "$K" sync --all
git -C "$K" worktree remove "$F/k-b"; nohook "$K" --detach "$F/k-b"
check "stesso percorso, sync --all --json: 0" 0 "" "$K" sync --all --json
expect "sync --all --json: coppia retired con kept memory/b.md" "$RB/ruby" -rjson -e 'd = JSON.parse(File.read(ARGV[0]))["deleted"]; exit(d.any? { _1["reason"] == "retired" && _1["kept"].map { |k| k["path"] } == ["memory/b.md"] } ? 0 : 1)' "$V/out"
expect "copia di b.md conservata" test "$(cat "$KEPT/$KB/memory/b.md")" = b

# wt remove has checked the worktree against the hub: no copy.
echo c > "$K/memory/c.md"; nohook "$K" --detach "$F/k-c"
check "k-c registrato" 0 "[REGISTERED]" "$K" sync --all
KC=$(cat "$K/.git/worktrees/k-c/wt-pair-id"); rm "$F/k-c/memory/c.md"
check "wt remove dopo una cancellazione: 0" 0 "[REMOVED]" "$K" remove "$F/k-c"
expect "wt remove: nessuna riga [KEPT] e nessuna copia" sh -c "! grep -qF '[KEPT]' '$V/out' && test ! -e '$KEPT/$KC'"

# A copy that cannot move: 20, the pair stays; then the next command completes.
echo d > "$K/memory/d.md"; nohook "$K" --detach "$F/k-d"
check "k-d registrato" 0 "[REGISTERED]" "$K" sync --all
KD=$(cat "$K/.git/worktrees/k-d/wt-pair-id"); rm "$F/k-d/memory/d.md"
check "d.md cancellato nell'hub: 0" 0 "" "$K" sync --all
git -C "$K" worktree remove "$F/k-d"; chmod 500 "$KEPT"
check "copia non spostabile: 20" 20 "cannot keep the copies of pair $KD" "$K" sync --all
expect "coppia conservata" test -d "$K/.git/unison/pairs/$KD"
chmod 700 "$KEPT"
check "permessi ripristinati: 0 con [KEPT]" 0 "[KEPT] $REAL/f6/k-d: memory/d.md" "$K" sync --all

# The real race (proof E52): git worktree remove slowed down by strace, wt sync --all in the window.
if command -v strace >/dev/null; then
  RC="$F/race"; keeprepo "$RC"; nohook "$RC" --detach "$F/r-a"
  check "corsa: r-a registrato" 0 "[REGISTERED]" "$RC" sync --all
  RID=$(cat "$RC/.git/worktrees/r-a/wt-pair-id")
  strace -f -qq -o /dev/null -e trace=unlink,unlinkat,rmdir -e inject=unlink,unlinkat,rmdir:delay_enter=1500ms \
    git -C "$RC" worktree remove "$F/r-a" >/dev/null 2>&1 &
  GP=$!
  for _ in $(seq 1 400); do { [ -e "$F/r-a/handoff.md" ] && [ -e "$F/r-a/memory/x.md" ] && [ -e "$F/r-a/memory/b.md" ]; } || break; sleep 0.02; done
  expect "corsa: finestra con .git ancora presente" test -e "$F/r-a/.git"
  ( cd "$RC" && wtenv wt sync --all ) >"$V/out" 2>"$V/err"; echo "info  corsa: sync --all nella finestra exit=$?"
  wait $GP
  check "corsa: sync --all dopo la rimozione: 0" 0 "" "$RC" sync --all
  expect "corsa: ogni file sparito dall'hub ha la sua copia" sh -c 'for p in handoff.md memory/x.md memory/b.md; do test -e "$1/$p" || test -e "$1/.git/unison/state/kept/$2/$p" || exit 1; done' _ "$RC" "$RID"
  echo "info  corsa: file assenti nell'hub: $(cd "$RC" && for p in handoff.md memory/x.md memory/b.md; do [ -e "$p" ] || printf '%s ' "$p"; done)"
else
  echo "info  strace manca: corsa vera non provata"
fi

# Unison must not run again on a worktree that lost .git: a stand-in unison removes .git and
# memory/b.md of p5-a after its first run, which confirmbigdel stops (handoff.md deleted).
P5="$F/p5"; keeprepo "$P5"; nohook "$P5" --detach "$F/p5-a"; nohook "$P5" --detach "$F/p5-b"
check "p5: due worktree registrati" 0 "" "$P5" sync --all
U="$F/ubin"; mkdir -p "$U"
cat > "$U/unison" <<EOF
#!/bin/sh
/usr/bin/unison "\$@"; c=\$?
case "\$*" in *"$REAL/f6/p5-a"*) if [ ! -e "$F/p5.flag" ]; then : > "$F/p5.flag"; rm -f "$F/p5-a/.git" "$F/p5-a/memory/b.md"; fi;; esac
exit \$c
EOF
chmod +x "$U/unison"; rm "$F/p5-a/handoff.md"
WTPATH="$U:$DEF" check "unison di nuovo dopo .git sparito: 20" 20 "Unison did not start" "$P5" sync --all
expect "unison di appoggio usato" test -e "$F/p5.flag"
expect "b.md resta nell'hub e in p5-b" sh -c "test -e '$P5/memory/b.md' && test -e '$F/p5-b/memory/b.md'"

section "N. wt remove con un worktree interno che Git non elenca lì (lotto 6d, ICH-790)"
# outer/inner registered; inner ignored by outer. A file only in inner, never synchronized.
O="$F/nest"; keeprepo "$O"; printf '%s\n' /inner /nested /nwt /locked "/inn*" >> "$O/.git/info/exclude"
nohook "$O" --detach "$F/o"; nohook "$O" --detach "$F/o/inner"
check "nest: o e o/inner registrati" 0 "" "$O" sync --all
echo new > "$F/o/inner/memory/new.md"
git -C "$O" worktree move "$F/o" "$F/o2"
check "dopo git worktree move: wt attach o2" 0 "" "$O" attach "$F/o2"
check "wt remove o2: 20, inner dentro" 20 "the worktree $REAL/f6/o2/inner is inside it" "$O" remove "$F/o2"
expect "o2 e inner/memory/new.md restano" sh -c "test -d '$F/o2' && test -e '$F/o2/inner/memory/new.md'"
expect "nessuna sync: new.md non è nell'hub" test ! -e "$O/memory/new.md"
check "remove --json: 20" 20 "" "$O" remove "$F/o2" --json
expect "remove --json: JSON valido con removed false" "$RB/ruby" -rjson -e 'exit(JSON.parse(File.read(ARGV[0]))["removed"] == false ? 0 : 1)' "$V/out"
WTX=(GIT_DIR="$O/.git"); check "GIT_DIR ereditata: 20" 20 "is inside it" "$O" remove "$F/o2"; WTX=()
git -C "$O" worktree prune
check "inner tolto da prune: 20, .git che non porta a nulla" 20 "which does not exist" "$O" remove "$F/o2"
expect "dopo prune: inner resta" test -e "$F/o2/inner/memory/new.md"

# Relative paths of Git, the outer worktree moved to another depth.
RL="$F/rel"; keeprepo "$RL"; echo /inner >> "$RL/.git/info/exclude"
nohook "$RL" --detach "$F/rl-o"; git -C "$RL" -c core.hooksPath=/dev/null -c worktree.useRelativePaths=true worktree add -q --detach "$F/rl-o/inner"
expect "percorso relativo nel .git interno" grep -q '^gitdir: \.\.' "$F/rl-o/inner/.git"
check "rel: registrati" 0 "" "$RL" sync --all
mkdir -p "$F/deep"; git -C "$RL" worktree move "$F/rl-o" "$F/deep/rl-o2"
check "rel: attach del percorso nuovo" 0 "" "$RL" attach "$F/deep/rl-o2"
check "rel: remove a un'altra profondità: 20" 20 "which does not exist" "$RL" remove "$F/deep/rl-o2"
expect "rel: inner resta" test -e "$F/deep/rl-o2/inner/.git"

# A directory that wt cannot read; a nested repository with its own worktree, which does not block.
nohook "$O" --detach "$F/u"; check "u registrato" 0 "" "$O" sync --all
mkdir -p "$F/u/locked"; chmod 000 "$F/u/locked"
check "cartella illeggibile: 20" 20 "wt cannot tell whether a worktree is inside it" "$O" remove "$F/u"
chmod 700 "$F/u/locked"; expect "u resta" test -e "$F/u/.git"
nohook "$O" --detach "$F/v"; check "v registrato" 0 "" "$O" sync --all
newrepo "$F/v/nested"; git -C "$F/v/nested" worktree add -q --detach "$F/v/nwt"
check "repository annidato con un suo worktree: remove 0" 0 "[REMOVED]" "$O" remove "$F/v"

# Not UTF-8 and without locale: the inner name in bytes.
H="$F/hos"; keeprepo "$H"; echo "/inn*" >> "$H/.git/info/exclude"; IN=$'inn\xe9r'
nohook "$H" --detach "$F/ho"; nohook "$H" --detach "$F/ho/$IN"
check "ostile: registrati" 0 "" "$H" sync --all
git -C "$H" worktree move "$F/ho" "$F/ho2"
check "ostile: attach" 0 "" "$H" attach "$F/ho2"
check "ostile: remove con un interno non UTF-8: 20" 20 "is inside it" "$H" remove "$F/ho2"
expect "ostile: nome in byte nel messaggio" grep -qF "$REAL/f6/ho2/$IN" "$V/err"

section "O. wt hook pre-tool-use con un worktree dentro un altro (lotto 6e, ICH-791)"
# The case of the issue: hk-o and hk-o/inner registered, inner ignored, hk-o moved to hk-o2, a file
# only in inner. Before the fix the hook exited with 0 and Git deleted inner (E54).
P="$F/hk"; keeprepo "$P"; printf '%s\n' /inner /locked >> "$P/.git/info/exclude"
nohook "$P" --detach "$F/hk-o"; nohook "$P" --detach "$F/hk-o/inner"; nohook "$P" --detach "$F/hk-t"
check "hk: registrati" 0 "" "$P" sync --all
echo only > "$F/hk-o/inner/memory/only.md"
git -C "$P" worktree move "$F/hk-o" "$F/hk-o2"
check "hk: wt attach hk-o2" 0 "" "$P" attach "$F/hk-o2"
pre "caso della issue: rimozione di hk-o2 bloccata" 2 "Git does not list it at this path" "$P" "$P" "git -C $P worktree remove $F/hk-o2"
expect "il messaggio nomina git worktree repair dell'interno" grep -qF "git worktree repair $REAL/f6/hk-o2/inner" "$V/err"
expect "hk-o2/inner/memory/only.md resta" test -e "$F/hk-o2/inner/memory/only.md"
pre "D9: anche la rimozione di un terzo worktree è bloccata" 2 "is inside the worktree" "$P" "$P" "git worktree remove $F/hk-t"
expect "hk-t resta" test -e "$F/hk-t/.git"
WTX=(LC_ALL=C GIT_DIR="$P/.git"); pre "senza locale e con GIT_DIR: 2" 2 "Git does not list it at this path" "$P" "$P" "git -C $P worktree remove $F/hk-o2"; WTX=()
pre "un comando che non è una rimozione: 0" 0 "" "$P" "$P" "git status"; quiet "un comando che non è una rimozione"

# The way out of the message: repair, attach, then wt remove of the inner worktree.
git -C "$P" worktree repair "$F/hk-o2/inner" >/dev/null 2>&1
check "dopo repair: sync --all 20 (recovery)" 20 "" "$P" sync --all
check "wt attach dell'interno: 0" 0 "" "$P" attach "$F/hk-o2/inner"
expect "only.md arriva nell'hub" test -e "$P/memory/only.md"
pre "interno elencato lì: 2 con wt remove dell'interno" 2 "wt remove $REAL/f6/hk-o2/inner" "$P" "$P" "git worktree remove $F/hk-o2"
check "wt remove dell'interno: 0" 0 "[REMOVED]" "$P" remove "$F/hk-o2/inner"
pre "senza interni la rimozione passa: 0" 0 "" "$P" "$P" "git worktree remove $F/hk-o2"; quiet "rimozione senza interni"

# A directory that the hook cannot read blocks a removal and nothing else.
mkdir -p "$F/hk-t/locked"; chmod 000 "$F/hk-t/locked"
pre "cartella illeggibile: 2" 2 "cannot read" "$P" "$P" "git worktree remove $F/hk-o2"
pre "cartella illeggibile, comando che non è una rimozione: 0" 0 "" "$P" "$P" "ls"
chmod 700 "$F/hk-t/locked"

# A worktree that Git lists inside another one but whose directory is gone: Git deletes nothing.
nohook "$P" --detach "$F/hk-t/inner"; check "hk-t/inner registrato" 0 "" "$P" sync --all
rm -rf "$F/hk-t/inner"
pre "interno elencato senza cartella: 0" 0 "" "$P" "$P" "git worktree remove $F/hk-o2"

section "P. Blocco di wt in info/exclude (lotto 6f, ICH-703)"
BEGINL='# BEGIN wt-sync: lines rewritten by wt init'
X="$F/ex"; XE="$X/.git/info/exclude"
newrepo "$X"; printf '/build\n' >>"$XE"
check "init crea il blocco" 0 "" "$X" init
expect "blocco in fondo, riga dell'utente prima" sh -c "tail -6 '$XE' | tr '\n' '|' | grep -qxF '/build|$BEGINL|/CLAUDE.md|/handoff.md|/memory|# END wt-sync|'"
expect "blocco chiuso da # END wt-sync" sh -c "tail -1 '$XE' | grep -qxF '# END wt-sync'"
INODE=$(stat -c %i "$XE"); check "init ripetuto" 0 "" "$X" init
expect "init ripetuto non riscrive il file" test "$(stat -c %i "$XE")" = "$INODE"
nohook "$X" --detach "$F/ex-a"; check "sync --all registra ex-a" 0 "" "$X" sync --all
mkdir -p "$F/ex-a/memory"; echo nota > "$F/ex-a/memory/n.md"; check "sync --all porta memory/n.md" 0 "" "$X" sync --all
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - handoff.md\n' > "$X/.git/unison/config.yml"
check "doctor con memory tolto: 20" 20 "has lines that wt init removes: /memory: run 'wt init'" "$X" doctor
check "init toglie /memory" 0 "Removed from $REAL/f6/ex/.git/info/exclude: /memory. Git shows these paths again" "$X" init
expect "/memory sparita, /build resta" sh -c "! grep -qx /memory '$XE' && grep -qx /build '$XE'"
expect "memory/ visibile a Git nel worktree" sh -c "git -C '$F/ex-a' status --porcelain | grep -qF '?? memory/'"
check "doctor dopo init: 0" 0 "ok       exclude:" "$X" doctor
check "wt remove rifiuta ex-a con le copie di memory: 20" 20 "" "$X" remove "$F/ex-a"
expect "memory/n.md di ex-a intatto" test -f "$F/ex-a/memory/n.md"
check "init dal worktree non scrive" 0 "" "$F/ex-a" init
expect "nessuna riga Removed la seconda volta" sh -c "! grep -q Removed '$V/out'"
check "hooks install --local" 0 "" "$X" hooks install --local
expect "riga di --local dopo il blocco" sh -c "tail -1 '$XE' | grep -qxF /.claude/settings.local.json"
check "init dopo --local" 0 "" "$X" init
expect "riga di --local conservata" grep -qxF /.claude/settings.local.json "$XE"
# CRLF written by an editor: Git drops the CR (E55), and so does wt.
sed -i 's/$/\r/' "$XE"; INODE=$(stat -c %i "$XE")
check "init con CRLF" 0 "" "$X" init
expect "CRLF: file non riscritto" test "$(stat -c %i "$XE")" = "$INODE"
check "doctor con CRLF: 0" 0 "ok       exclude:" "$X" doctor

# Adoption: lines of an earlier wt without the block, memory taken out before the upgrade.
X2="$F/ex2"; newrepo "$X2"; mkdir -p "$X2/.git/unison"
printf '# mine\n/CLAUDE.md\n*.log\n/handoff.md\n/memory\n!keep.log' > "$X2/.git/info/exclude"
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - handoff.md\n' > "$X2/.git/unison/config.yml"
check "doctor prima dell'adozione: 20" 20 "has lines that wt init removes: /memory" "$X2" doctor
check "init adotta e toglie /memory" 0 ": /memory. Git shows these paths again" "$X2" init
expect "adozione: righe dell'utente prima, blocco in fondo" sh -c "tr '\n' '|' < '$X2/.git/info/exclude' | grep -qxF '# mine|*.log|!keep.log|$BEGINL|/CLAUDE.md|/handoff.md|# END wt-sync|'"
echo /memory >> "$X2/.git/info/exclude"; check "init dopo l'adozione" 0 "" "$X2" init
expect "riga /memory aggiunta dopo resta dell'utente" sh -c "tail -1 '$X2/.git/info/exclude' | grep -qx /memory"

# Markers that wt cannot read: nothing is written.
X3="$F/ex3"; newrepo "$X3"; printf '%s\n/memory\n' "$BEGINL" >> "$X3/.git/info/exclude"
SUM=$(sha256sum < "$X3/.git/info/exclude")
check "BEGIN senza END: 20" 20 "fix the file by hand" "$X3" init
expect "nessuno stato e file identico" sh -c "test ! -e '$X3/.git/unison' && test \"\$(sha256sum < '$X3/.git/info/exclude')\" = '$SUM'"
printf '# END wt-sync\n%s\n# END wt-sync\n' "$BEGINL" > "$X3/.git/info/exclude"
check "END prima di BEGIN: 20" 20 "fix the file by hand" "$X3" init
printf '%s\n# END wt-sync\n' "$BEGINL" > "$X3/.git/info/exclude"; check "blocco sistemato a mano: 0" 0 "" "$X3" init
sed -i '/^# END wt-sync$/d' "$X3/.git/info/exclude"
check "doctor con END cancellato: 20 senza run wt init" 20 "fix the file by hand" "$X3" doctor
expect "doctor non nomina wt init per i confini" sh -c "! grep 'exclude:' '$V/out' | grep -q \"run 'wt init'\""

# A link stays a link; a read-only file is refused.
X4="$F/ex4"; newrepo "$X4"; mv "$X4/.git/info/exclude" "$F/shared-exclude"; chmod 640 "$F/shared-exclude"
ln -s "$F/shared-exclude" "$X4/.git/info/exclude"
check "init attraverso un link" 0 "" "$X4" init
expect "il link resta un link" test -L "$X4/.git/info/exclude"
expect "il bersaglio ha il blocco e il modo 640" sh -c "grep -qxF '$BEGINL' '$F/shared-exclude' && test \$(stat -c %a '$F/shared-exclude') = 640"
expect "nessun temporaneo in info/" test "$(LC_ALL=C ls -A "$X4/.git/info")" = exclude
X5="$F/ex5"; newrepo "$X5"; chmod 444 "$X5/.git/info/exclude"; SUM=$(sha256sum < "$X5/.git/info/exclude")
check "info/exclude in sola lettura: 20" 20 "is not writable" "$X5" init
expect "file in sola lettura identico" test "$(sha256sum < "$X5/.git/info/exclude")" = "$SUM"

# Without a locale: a repository that is not ASCII, a line of the user that is not UTF-8.
X6="$F/ex ünï"; newrepo "$X6"; printf 'caf\xe9\n' > "$X6/.git/info/exclude"
check "init con una riga non UTF-8, senza locale" 0 "" "$X6" init
expect "riga non UTF-8 conservata" sh -c "head -c 5 '$X6/.git/info/exclude' | od -An -tx1 | grep -q 'e9 0a'"
printf 'version: 1\npaths:\n  - nötes.md\n' > "$X6/.git/unison/config.yml"
check "init con un percorso non ASCII" 0 "Removed from" "$X6" init
expect "/nötes.md nel blocco" grep -qxF /nötes.md "$X6/.git/info/exclude"
printf '/old\xff\n' > "$V/bad"; sed -i "/^\/nötes.md$/r $V/bad" "$X6/.git/info/exclude"
check "doctor con una riga non UTF-8 nel blocco: 20" 20 "has lines that wt init removes: /old" "$X6" doctor
check "doctor --json con la stessa riga" 20 "" "$X6" doctor --json
expect "JSON valido con U+FFFD" "$RB/ruby" -rjson -e 'c = JSON.parse(File.read(ARGV[0]))["checks"].find { _1["name"] == "exclude" }; exit(c["message"].include?("/old\uFFFD") ? 0 : 1)' "$V/out"

section "Q. wt init rilegge i worktree sotto il lock (lotto 6f, ICH-704)"
Q="$F/q"; newrepo "$Q"; mkdir -p "$Q/.git/unison"; SUM=$(sha256sum < "$Q/.git/info/exclude")
flock "$Q/.git/unison/sync.lock" sleep 4 & HOLDER=$!
sleep 0.5
( cd "$Q" && wtenv wt init ) >"$V/out" 2>"$V/err" & WTPID=$!
sleep 1.5
nohook "$Q" --detach "$Q/memory/w1"
wait "$WTPID"; QCODE=$?; wait "$HOLDER"
N=$((N + 1))
if [ "$QCODE" = 20 ] && grep -qF "memory: contains the worktree memory/w1" "$V/err"; then OKN=$((OKN + 1)); echo "ok  worktree creato durante l'attesa del lock: 20 (exit=$QCODE)"; else ko "worktree creato durante l'attesa del lock: exit=$QCODE, atteso 20"; fi
expect "restano solo .git/unison e sync.lock" test "$(LC_ALL=C ls -A "$Q/.git/unison")" = sync.lock
expect "info/exclude invariato" test "$(sha256sum < "$Q/.git/info/exclude")" = "$SUM"
check "doctor senza config.yml: 20" 20 "run 'wt init'" "$Q" doctor

section "H. Costo di avvio dell'hook"
bash_json "git status" "$R"
ms() { local s e; s=$(date +%s%N); ( cd "$R" && wtenv "$@" ) <"$V/in" >/dev/null 2>&1; e=$(date +%s%N); echo $(((e - s) / 1000000)); }
med() { sort -n | sed -n 4p; }
HOOK_MS=$(for i in 1 2 3 4 5 6 7; do ms wt hook pre-tool-use; done | med)
VERSION_MS=$(for i in 1 2 3 4 5 6 7; do ms wt version; done | med)
echo "info  mediana di 7: wt hook pre-tool-use (non rimozione) ${HOOK_MS} ms, wt version ${VERSION_MS} ms"
expect "l'hook senza rimozione costa meno di wt version" test "$HOOK_MS" -lt "$VERSION_MS"

section "R. I comandi del README sulla gem installata (lotto 6g, ICH-782)"
# The quick start of README.md in a repository with the default shared paths: wt init, a linked
# worktree registered by the post-checkout hook, one edit, one synchronization.
RM="$F/readme"; newrepo "$RM"; mkdir -p "$RM/memory"; echo "# hub" > "$RM/CLAUDE.md"; echo h > "$RM/handoff.md"; echo a > "$RM/memory/a.md"
check "README: wt init" 0 "Initialized wt in $REAL/f6/readme/.git/unison" "$RM" init
expect "README: init stampa tre righe" test "$(wc -l < "$V/out")" = 3
expect "README: init: Shared paths" grep -qxF "Shared paths: CLAUDE.md, handoff.md, memory" "$V/out"
expect "README: init: post-checkout" grep -qF "Installed the post-checkout hook: $REAL/f6/readme/.git/hooks/post-checkout" "$V/out"
expect "README: config.yml con i default" grep -qxF "auto_merge_text: true" "$RM/.git/unison/config.yml"
expect "README: blocco in info/exclude" sh -c "grep -qxF '# BEGIN wt-sync: lines rewritten by wt init' '$RM/.git/info/exclude' && grep -qxF '# END wt-sync' '$RM/.git/info/exclude'"
( cd "$RM" && wtenv git worktree add -q -b feature "$RM/.claude/worktrees/feature" ) >"$V/out" 2>"$V/err"
expect "README: git worktree add registra il worktree" grep -qF "[REGISTERED] .claude/worktrees/feature: new pair" "$V/err"
expect "README: git worktree add lo sincronizza" grep -qF "[OK] .claude/worktrees/feature: synchronization complete" "$V/err"
echo "nota dal worktree" >> "$RM/.claude/worktrees/feature/CLAUDE.md"
check "README: wt sync --all" 0 "All replicas hold the same files after 1 pass" "$RM" sync --all
expect "README: la modifica arriva nell'hub" grep -qF "nota dal worktree" "$RM/CLAUDE.md"
check "README: wt status" 0 "" "$RM" status
check "README: wt list" 0 "[REGISTERED] .claude/worktrees/feature: feature" "$RM" list
check "README: wt doctor" 0 "ok       config: shared paths: CLAUDE.md, handoff.md, memory" "$RM" doctor
check "README: wt hooks install --local" 0 "SessionStart: added" "$RM" hooks install --local

# A shared path that Git tracks stops wt init with 20 before any write.
RT="$F/readme-tracked"; newrepo "$RT"; echo "# tracked" > "$RT/CLAUDE.md"
git -C "$RT" add -f CLAUDE.md; git -C "$RT" -c user.name=v -c user.email=v@e commit -q -m tracked
check "README: wt init con un percorso tracciato: 20" 20 "is tracked by Git" "$RT" init
expect "README: init rifiutata non scrive .git/unison" test ! -e "$RT/.git/unison"

# The conflict flow: wt sync 10, --manual first, --apply, and a conflict of another worktree.
RW="$RM/.claude/worktrees/feature"
echo "versione hub" > "$RM/CLAUDE.md"; echo "versione worktree" > "$RW/CLAUDE.md"
check "README: conflitto, wt sync esce con 10" 10 "[CONFLICT] .claude/worktrees/feature: CLAUDE.md (merge conflict)" "$RM" sync
check "README: wt conflicts" 0 "[CONFLICT] .claude/worktrees/feature: CLAUDE.md" "$RM" conflicts
check "README: wt list con il conflitto esce con 0" 0 "conflict" "$RM" list
check "README: wt resolve --root prima di --manual: 10" 10 "--manual" "$RM" resolve CLAUDE.md --worktree "$RW" --root
expect "README: --root prima di --manual non scrive l'hub" test "$(cat "$RM/CLAUDE.md")" = "versione hub"
expect "README: --root prima di --manual non scrive il worktree" test "$(cat "$RW/CLAUDE.md")" = "versione worktree"
( cd "$RM" && wtenv git worktree add -q --detach "$RM/.claude/worktrees/other" ) >"$V/out" 2>"$V/err"
check "README: resolve del conflitto di un altro worktree: 20" 20 "name that worktree with --worktree" "$RM/.claude/worktrees/other" resolve CLAUDE.md
check "README: wt resolve --manual" 0 "manual/hub.md" "$RM" resolve CLAUDE.md --worktree "$RW" --manual
printf 'hub e worktree\n' > "$F/readme-merged.md"
check "README: wt resolve --apply" 0 "[RESOLVED]" "$RM" resolve CLAUDE.md --worktree "$RW" --apply "$F/readme-merged.md"
expect "README: --apply scrive nell'hub" test "$(cat "$RM/CLAUDE.md")" = "hub e worktree"
expect "README: --apply scrive nel worktree" test "$(cat "$RW/CLAUDE.md")" = "hub e worktree"
check "README: wt attach --json: 64" 64 "invalid option: --json" "$RM" attach --json
check "README: wt list --json: 64" 64 "invalid option: --json" "$RM" list --json

section "Z. Ambiente dell'utente intatto"
expect "~/.unison invariato" test "$(stat -c %Y "$HOME/.unison" 2>/dev/null || echo none)" = "$UNISON_BEFORE"
expect "~/.claude/settings.json dell'utente invariato" test "$(sha256sum "$HOME/.claude/settings.json" 2>/dev/null || echo none)" = "$USER_SETTINGS_BEFORE"

echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

#!/usr/bin/env bash
# Verify of the phase 2 batch (PR #2) on the installed wt: wt init, wt doctor and the common CLI.
# Usage: fase2.sh <temporary dir with bin/ and gh/> <dir of the ruby binary>
# One line per proof; the full capture only on a mismatch. See section 5 of .claude/skills/verify/SKILL.md.
V=$1
RB=$2
DEF="$V/bin:$RB:/usr/bin"
REAL=$(realpath "$V")
VERSION=$("$RB/ruby" -r "$(realpath "$(dirname "$0")/../../lib/wt/version.rb")" -e 'print Wt::VERSION')   # of this checkout: the gem under test
mkdir -p "$V/home" "$V/cwd"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1   # only for the git commands of the scenarios
N=0; OKN=0
EXTRA=()

wtenv() { env -i "${EXTRA[@]}" HOME="$V/home" PATH="${WT_PATH:-$DEF}" GEM_HOME="$V/gh" GEM_PATH="$V/gh" "$@"; }
ko() { echo "KO  $1"; sed "s|$REAL/||g; s/^/    out| /" "$V/out" | head -10; sed "s|$REAL/||g; s/^/    err| /" "$V/err" | head -10; }

# check <label> <exit> <text expected in stdout or stderr, or ''> <dir> <wt arguments...>
check() {
  local label=$1 want=$2 needle=$3 dir=$4; shift 4
  ( cd "$dir" && wtenv wt "$@" ) >"$V/out" 2>"$V/err"
  local code=$?
  N=$((N + 1))
  if [ "$code" = "$want" ] && { [ -z "$needle" ] || grep -qF -- "$needle" "$V/out" "$V/err"; } && ! grep -qE "\.rb:[0-9]+:in " "$V/err"; then
    OKN=$((OKN + 1)); echo "ok  $label (exit=$code)"
  else
    ko "$label: exit=$code, atteso $want con «$needle»"
  fi
}
# expect <label> <shell test...>: an observation of the state left by the previous command.
expect() { local label=$1; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then OKN=$((OKN + 1)); echo "ok  $label"; else echo "KO  $label"; fi; }
newrepo() { git init -q -b master "$1"; git -C "$1" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init; }
section() { echo; echo "=== $*"; }
now() { date +%s%N; }
tenths() { echo $(( ($(now) - $1) / 100000000 )); }
wtlines() { grep -c '^/' "$1"; }
names() { LC_ALL=C ls -A "$1" | tr '\n' ' '; }

section "A. CLI comune"
check "version" 0 "wt $VERSION" "$V/cwd" version
check "version --json" 0 "{\"version\":\"$VERSION\"}" "$V/cwd" version --json
check "help elenca init e doctor" 0 "doctor [--json]" "$V/cwd" help
# `hooks install` is public (batch 6a); the internal commands are `merge-helper` and `hook`.
expect "help non elenca i comandi interni" bash -c "! grep -qE 'merge-helper|^  hook ' '$V/out'"
check "help init" 0 "Usage: wt init" "$V/cwd" help init
check "doctor --help" 0 "Print the checks as JSON" "$V/cwd" doctor --help
check "nessun comando" 64 "wt: missing command" "$V/cwd"
check "comando sconosciuto" 64 "wt: unknown command 'bogus'" "$V/cwd" bogus
check "opzione sconosciuta" 64 "wt: invalid option: --bogus" "$V/cwd" --bogus
check "version extra" 64 "unexpected argument 'extra'" "$V/cwd" version extra
check "init extra" 64 "unexpected argument 'extra'" "$V/cwd" init extra
check "init --json" 64 "invalid option: --json" "$V/cwd" init --json
check "doctor --jsno nomina l'opzione" 64 "invalid option: --jsno" "$V/cwd" doctor --jsno
check "doctor extra" 64 "Usage: wt doctor [--json]" "$V/cwd" doctor extra
check "INIT maiuscolo" 64 "unknown command 'INIT'" "$V/cwd" INIT

section "B. flusso principale"
R="$V/repo"; newrepo "$R"; mkdir -p "$R/memory" "$R/src/memory" "$R/sub/dir"; echo "# hub" > "$R/CLAUDE.md"; echo n > "$R/memory/n.md"; echo c > "$R/src/memory/c.rb"
git -C "$R" -c core.hooksPath=/dev/null worktree add -q -b feature "$R/.claude/worktrees/feature"; F="$R/.claude/worktrees/feature"
U="$R/.git/unison"; X="$R/.git/info/exclude"
check "doctor prima di init" 20 "does not exist: run 'wt init'" "$R" doctor
expect "doctor non crea lo stato" test ! -e "$U"
check "init dal main worktree" 0 "Initialized wt in $REAL/repo/.git/unison" "$R" init
expect "stato: cartelle 700, file 600" test "$(stat -c '%a' "$U" "$U/pairs" "$U/conflicts" "$U/state" "$U/config.yml" "$U/sync.lock" | tr '\n' ' ')" = "700 700 700 700 600 600 "
expect "config.yml di default" test "$(cat "$U/config.yml")" = "$(printf 'version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nmax_passes: 5\nlock_timeout_seconds: 30\nauto_merge_text: true')"
expect "info/exclude: tre righe ancorate nel blocco di wt (ICH-703)" test "$(tail -5 "$X" | tr '\n' '|')" = "# BEGIN wt-sync: lines rewritten by wt init|/CLAUDE.md|/handoff.md|/memory|# END wt-sync|"
expect "git status: CLAUDE.md e memory nascosti, src/memory visibile" test "$(git -C "$R" status --short --untracked-files=all | tr '\n' ' ')" = "?? .claude/worktrees/feature/ ?? src/memory/c.rb "
echo "# wt" > "$F/CLAUDE.md"; mkdir -p "$F/memory"; echo x > "$F/memory/x.md"
expect "git status nel worktree: pulito" test -z "$(git -C "$F" status --short --untracked-files=all)"
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory/\n  - ./notes.md\nlock_timeout_seconds: 7\n' > "$U/config.yml"; sha=$(sha256sum < "$U/config.yml")
check "init ripetuto dal worktree" 0 "Shared paths: CLAUDE.md, memory, notes.md" "$F" init
check "init ripetuto da una sottocartella" 0 "wt is already initialized in $REAL/repo/.git/unison" "$R/sub/dir" init
expect "config.yml cambiata a mano resta uguale" test "$sha" = "$(sha256sum < "$U/config.yml")"
expect "nessun file di wt nel worktree" test "$(names "$F")" = ".git CLAUDE.md memory "
expect "nessuno stato nella directory Git del worktree" test ! -e "$R/.git/worktrees/feature/unison"
expect "exclude: /notes.md aggiunta una volta" test "$(grep -c '^/notes.md$' "$X")" = 1
check "doctor dal main" 0 "ok       exclude: $REAL/repo/.git/info/exclude" "$R" doctor
check "doctor dal worktree" 0 "ok       repository: main worktree $REAL/repo, Git directory $REAL/repo/.git" "$F" doctor
( cd "$R" && wtenv wt doctor --json ) > "$V/doctor.json" 2>/dev/null
# A binary has no check of Ruby. Batch 6a adds "claude hooks", a warning in a HOME without the hooks of Claude Code, and "wt".
expect "doctor --json letto da un parser" "$RB/ruby" -rjson -e 'd = JSON.parse(File.read(ARGV[0])); s = d["checks"].to_h { |c| [c["name"], c["status"]] }; exit(d["ok"] == true && s.keys - ["ruby"] == ["git", "unison", "repository", "state", "config", "exclude", "hook", "claude hooks", "wt"] && s.reject { |k, _| k == "claude hooks" }.values.uniq == ["ok"] && s["claude hooks"] == "warning" ? 0 : 1)' "$V/doctor.json"
check "doctor --json due volte" 0 '"ok":true' "$R" doctor --json --json

section "C. errori"
A="$V/tracked"; newrepo "$A"; echo x > "$A/CLAUDE.md"; git -C "$A" add CLAUDE.md; git -C "$A" -c user.name=v -c user.email=v@e commit -q -m track
check "percorso tracciato: init si ferma" 20 "CLAUDE.md: is tracked by Git" "$A" init
expect "percorso tracciato: nessuno stato, exclude intatto" test ! -e "$A/.git/unison" -a "$(wtlines "$A/.git/info/exclude")" = 0
mkdir -p "$V/plain"; git init -q --bare "$V/bare.git"
check "init fuori da un repository" 20 "wt: not a Git repository: $REAL/plain" "$V/plain" init
check "doctor fuori da un repository" 20 "failed   repository: not a Git repository" "$V/plain" doctor
check "init in un repository bare" 20 "bare Git repositories are not supported" "$V/bare.git" init
check "doctor dentro .git" 20 "not inside a Git worktree" "$R/.git" doctor
mkdir -p "$V/onlygit" "$V/empty" "$V/fake"; ln -sf /usr/bin/git "$V/onlygit/git"
C="$V/nodeps"; newrepo "$C"
WT_PATH="$V/bin:$RB:$V/onlygit" check "init senza unison" 20 "wt: unison: command not found" "$C" init
WT_PATH="$V/bin:$RB:$V/empty" check "init senza git" 20 "wt: git: command not found" "$C" init
WT_PATH="$V/bin:$RB:$V/onlygit" check "doctor senza unison continua gli altri controlli" 20 "failed   state:" "$C" doctor
expect "dipendenze mancanti: nessuno stato" test ! -e "$C/.git/unison"
printf '#!/bin/sh\necho "unison version 2.99.1 (ocaml 5.4.1)"\n' > "$V/fake/unison"; chmod +x "$V/fake/unison"
WT_PATH="$V/bin:$RB:$V/fake:/usr/bin" check "Unison non provato: avviso e codice 0" 0 "warning  unison: 2.99.1 (wt is tested with Unison 2.54.0)" "$R" doctor
cp "$U/config.yml" "$V/config.saved"
printf 'version: 1\npaths:\n  - CLAUDE.md\n  - .claude\n' > "$U/config.yml"
check "T30: init rifiuta .claude" 20 ".claude: contains the worktree .claude/worktrees/feature" "$R" init
check "T30: doctor rifiuta .claude" 20 "failed   config: invalid shared paths: .claude: contains the worktree" "$R" doctor
printf 'version: 1\npaths:\n  - .claude/skills\n  - .claude/rules\n' > "$U/config.yml"
check "init accetta .claude/skills e .claude/rules" 0 "Shared paths: .claude/skills, .claude/rules" "$R" init
printf 'version: 1\npaths: [memory]\ncolour: red\n' > "$U/config.yml"
check "chiave sconosciuta: init" 20 'unknown key "colour"' "$R" init
check "chiave sconosciuta: doctor" 20 'failed   config:' "$R" doctor
printf 'version: 1\npaths: []\n' > "$U/config.yml"
check "lista vuota" 20 "paths must be a non-empty list" "$R" init
printf 'version: 2\npaths: [memory]\n' > "$U/config.yml"
check "version diversa da 1" 20 "version must be 1" "$R" init
printf 'version: 1\npaths: [../x, /etc, .git/hooks, .]\n' > "$U/config.yml"
check "quattro percorsi vietati, tutti elencati" 20 ".: is the whole repository" "$R" init
expect "elenco completo dei rifiuti" test "$(grep -c -E "segment|absolute|whole" "$V/err")" = 4
# Since the phase 3 (E19) link/x next to link is the same path as link: only link is checked.
ln -s memory "$R/link"; printf 'version: 1\npaths: [link, link/x]\n' > "$U/config.yml"
check "symlink nella allowlist" 20 "link: is a symbolic link" "$R" init
expect "link/x assorbito da link" bash -c "! grep -q 'link/x' '$V/err'"
printf 'version: 1\npaths: [link/x]\n' > "$U/config.yml"
check "percorso dentro un symlink" 20 "link/x: is inside the symbolic link link" "$R" init
cp "$V/config.saved" "$U/config.yml"
grep -v '^/memory$' "$X" > "$V/exclude.new"; cp "$V/exclude.new" "$X"
# Since ICH-703 the init with .claude/skills and .claude/rules took the default lines out of the block.
check "doctor segnala righe mancanti e righe da togliere" 20 "has no /CLAUDE.md, /memory, /notes.md; has lines that wt init removes: /.claude/skills, /.claude/rules: run 'wt init'" "$R" doctor
check "init ripara info/exclude" 0 "already initialized" "$R" init
check "doctor dopo la riparazione" 0 "ok       exclude" "$R" doctor
expect "una sola riga /memory" test "$(grep -c '^/memory$' "$X")" = 1

section "D. lock, segnali, concorrenza"
L="$U/sync.lock"
config() { printf 'version: 1\npaths:\n  - CLAUDE.md\n  - memory\n  - %s\nlock_timeout_seconds: %s\n' "$1" "$2" > "$U/config.yml"; }
hold() { flock "$L" sleep "$1" & HOLDER=$!; sleep 0.5; kill -0 "$HOLDER" || echo "KO  holder non attivo"; }
release() { pkill -P "$HOLDER" sleep; wait "$HOLDER" 2>/dev/null; }
config g.md 1; before=$(sha256sum < "$X"); hold 60
t=$(now); check "lock tenuto: timeout" 11 "wt: another wt process holds the lock" "$R" init; d=$(tenths "$t")
expect "il timeout dura circa 1 s (decimi: $d)" test "$d" -ge 10 -a "$d" -le 30
expect "timeout: info/exclude invariato" test "$before" = "$(sha256sum < "$X")"
t=$(now); check "doctor con il lock tenuto" 20 "has no /g.md" "$R" doctor; d=$(tenths "$t")
expect "doctor non aspetta il lock (decimi: $d)" test "$d" -le 8
release
config i.md 30; hold 3
t=$(now); check "init aspetta il lock e riesce" 0 "Shared paths: CLAUDE.md, memory, i.md" "$R" init; d=$(tenths "$t")
expect "l'attesa dura circa 2,5 s (decimi: $d)" test "$d" -ge 15
wait "$HOLDER" 2>/dev/null
config j.md 30; hold 60
( cd "$R" && exec env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt init ) >"$V/out" 2>"$V/err" & P=$!
sleep 1.5; kill -TERM "$P"; wait "$P"; code=$?
N=$((N + 1)); if [ "$code" = 143 ] && [ ! -s "$V/err" ] && ! grep -q '^/j.md$' "$X"; then OKN=$((OKN + 1)); echo "ok  SIGTERM in attesa del lock: exit=143, nessun output, nessuna scrittura"; else ko "SIGTERM in attesa del lock: exit=$code"; fi
cat > "$V/ctrlc.sh" <<EOF
#!/usr/bin/env bash
trap : INT
cd "$R" || exit 1
env -i HOME="$V/home" PATH="$DEF" GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt init
echo "exit=\$?"
sleep 15
EOF
tmux -L wtverify new-session -d -s v -x 200 -y 30 "bash '$V/ctrlc.sh'"; sleep 2.5
tmux -L wtverify send-keys -t v C-c; sleep 1.5
tmux -L wtverify capture-pane -p -J -t v | grep -v '^$' > "$V/pane.txt"; tmux -L wtverify kill-server 2>/dev/null
N=$((N + 1)); if [ "$(tr '\n' '|' < "$V/pane.txt")" = "^Cwt: interrupted|exit=130|" ] && ! grep -q '^/j.md$' "$X"; then OKN=$((OKN + 1)); echo "ok  Ctrl-C in tmux: una riga, exit=130, nessuna scrittura"; else echo "KO  Ctrl-C in tmux:"; sed 's/^/    pane| /' "$V/pane.txt" | head -12; fi
release
check "dopo il rilascio init riesce" 0 "Shared paths: CLAUDE.md, memory, j.md" "$R" init
expect "exclude: /j.md aggiunta" test "$(grep -c '^/j.md$' "$X")" = 1
K="$V/race"; newrepo "$K"
for i in 1 2 3 4 5; do ( cd "$K" && wtenv wt init >"$V/race.$i.out" 2>"$V/race.$i.err"; echo "exit=$?" >> "$V/race.$i.out" ) & done; wait
expect "cinque init insieme: tutti 0, uno solo crea" test "$(cat "$V"/race.?.out | grep -c '^exit=0$')" = 5 -a "$(cat "$V"/race.?.out | grep -c '^Initialized')" = 1 -a -z "$(cat "$V"/race.?.err)"
expect "cinque init insieme: tre righe in exclude, nessun file temporaneo" test "$(wtlines "$K/.git/info/exclude")" = 3 -a "$(names "$K/.git/unison")" = "config.yml conflicts pairs post-checkout state sync.lock "
check "doctor dopo i cinque init" 0 "ok       exclude" "$K" doctor

section "E. T18 sulla superficie, senza locale"
T="$V/repo con spazi ünï"; newrepo "$T"
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$V/wörk tree α"
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$V/before move"; git -C "$T" worktree move "$V/before move" "$V/after move ü"
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$V/new
line"
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$V/gone"; mv "$V/gone" "$V/gone.moved-away"
git -C "$T" -c core.hooksPath=/dev/null worktree add -q --detach "$T/trees/inside göne"; mv "$T/trees/inside göne" "$V/inside-gone.moved-away"
check "init dal worktree spostato, percorso non ASCII" 0 "Initialized wt in $REAL/repo con spazi ünï/.git/unison" "$V/after move ü" init
check "doctor dal worktree con Unicode" 0 "ok       repository: main worktree $REAL/repo con spazi ünï" "$V/wörk tree α" doctor
check "doctor dal worktree con un a capo nel nome" 0 "ok       exclude" "$V/new
line" doctor
EXTRA=(LC_ALL=C); check "LC_ALL=C: init dal main" 0 "already initialized" "$T" init; EXTRA=()
EXTRA=(LC_ALL=C); check "LC_ALL=C: doctor --json" 0 '"ok":true' "$T" doctor --json; EXTRA=()
EXTRA=(LANG=it_IT.UTF-8); check "locale UTF-8: doctor" 0 "ok       exclude" "$T" doctor; EXTRA=()
EXTRA=(RUBYOPT=-w); check "ruby -w: nessun avviso" 0 "already initialized" "$T" init; expect "ruby -w: stderr vuoto" test ! -s "$V/err"; EXTRA=()
printf 'version: 1\npaths:\n  - trees\n' > "$T/.git/unison/config.yml"
check "worktree prunable dentro il main worktree: trees rifiutato" 20 "trees: contains the worktree trees/inside göne" "$T" init
printf 'version: 1\npaths:\n  - nötes.md\n  - "dir ü/"\n' > "$T/.git/unison/config.yml"
check "percorsi condivisi non ASCII" 0 "Shared paths: nötes.md, dir ü" "$T" init
touch "$T/nötes.md"; mkdir -p "$T/dir ü"; touch "$T/dir ü/f" "$T/visible.md"
expect "Git ignora i percorsi non ASCII condivisi" test "$(git -C "$T" -c core.quotePath=false status --short --untracked-files=all | tr '\n' ' ')" = "?? visible.md "
check "doctor con percorsi non ASCII" 0 "ok       config: shared paths: nötes.md, dir ü" "$T" doctor
B8="$V/$(printf 'caf\xe9 repo')"; newrepo "$B8"; git -C "$B8" -c core.hooksPath=/dev/null worktree add -q --detach "$V/$(printf 'w\xff tree')"
check "nome con byte non UTF-8: init" 0 "Initialized wt in" "$B8" init
check "nome con byte non UTF-8: doctor" 0 "ok       exclude" "$V/$(printf 'w\xff tree')" doctor
expect "nome con byte non UTF-8: l'output testuale conserva il byte" grep -q "$(printf 'caf\xe9 repo')" "$V/out"
check "nome con byte non UTF-8: doctor --json" 0 '"ok":true' "$B8" doctor --json
cp "$V/out" "$V/doctor8.json"
expect "nome con byte non UTF-8: JSON valido con U+FFFD" "$RB/ruby" -rjson -e 't = File.read(ARGV[0], encoding: "UTF-8"); exit(t.valid_encoding? && JSON.parse(t)["checks"][3]["message"].include?("caf� repo") ? 0 : 1)' "$V/doctor8.json"
printf 'version: 1\npaths:\n  - memory\n  - .claude\n' > "$B8/.git/unison/config.yml"
git -C "$B8" -c core.hooksPath=/dev/null worktree add -q --detach "$B8/.claude/worktrees/$(printf 'x\xfe')"
check "nome con byte non UTF-8: errore di allowlist in JSON" 20 '"status":"failed"' "$B8" doctor --json
check "nome con byte non UTF-8: errore di allowlist in init" 20 ".claude: contains the worktree .claude/worktrees/" "$B8" init

section "F. nomi con caratteri speciali"
S="$V/special"; newrepo "$S"; mkdir -p "$S/.git/unison"
printf 'version: 1\npaths:\n  - "note *.md"\n  - "a[1]?"\n  - "dir with space/"\n  - "#hash"\n' > "$S/.git/unison/config.yml"
check "init con *, ?, [ e # nei nomi" 0 "Shared paths: note *.md, a[1]?, dir with space, #hash" "$S" init
touch "$S/note *.md" "$S/note x.md" "$S/a[1]?" "$S/a1x" "$S/#hash"; mkdir -p "$S/dir with space"; touch "$S/dir with space/f"
expect "Git ignora solo i nomi esatti" test "$(git -C "$S" status --short --untracked-files=all | tr '\n' ' ')" = '?? a1x ?? "note x.md" '
check "doctor con i nomi speciali" 0 "ok       exclude" "$S" doctor

section "G. errori di scrittura e stato parziale"
( cd "$S" && wtenv wt doctor > /dev/full ) 2>"$V/err"; code=$?; : > "$V/out"
N=$((N + 1)); if [ "$code" = 20 ] && grep -q "wt: cannot write to stdout" "$V/err"; then OKN=$((OKN + 1)); echo "ok  doctor > /dev/full (exit=20)"; else ko "doctor > /dev/full: exit=$code"; fi
( cd "$S" && wtenv wt init > /dev/full ) 2>"$V/err"; code=$?
N=$((N + 1)); if [ "$code" = 20 ] && grep -q "wt: cannot write to stdout" "$V/err"; then OKN=$((OKN + 1)); echo "ok  init > /dev/full (exit=20)"; else ko "init > /dev/full: exit=$code"; fi
Q="$V/readonly"; newrepo "$Q"; chmod a-w "$Q/.git"
check ".git non scrivibile" 20 "wt: cannot initialize wt: Permission denied" "$Q" init
chmod u+w "$Q/.git"; expect ".git non scrivibile: nessuno stato" test ! -e "$Q/.git/unison"
NI="$V/noinfo"; newrepo "$NI"; mv "$NI/.git/info" "$V/noinfo.info.moved-away"
check "cartella info mancante: init la crea" 0 "Initialized wt in" "$NI" init
expect "exclude creato con il blocco di tre righe" test "$(cat "$NI/.git/info/exclude" | tr '\n' '|')" = "# BEGIN wt-sync: lines rewritten by wt init|/CLAUDE.md|/handoff.md|/memory|# END wt-sync|"
P2="$V/partial"; newrepo "$P2"; ( cd "$P2" && wtenv wt init >/dev/null 2>&1 )
rmdir "$P2/.git/unison/pairs"
check "stato parziale: doctor" 20 "has no pairs: run 'wt init'" "$P2" doctor
check "stato parziale: init lo completa" 0 "already initialized" "$P2" init
expect "pairs/ ricreata" test -d "$P2/.git/unison/pairs"
: > "$P2/.git/unison/config.yml"
check "config.yml vuota: init non la riscrive" 20 "must be a YAML mapping" "$P2" init
expect "config.yml vuota resta vuota" test ! -s "$P2/.git/unison/config.yml"
ST="$V/staletmp"; newrepo "$ST"; mkdir -p "$ST/.git/unison"; echo junk > "$ST/.git/unison/config.yml.tmp"
check "file temporaneo residuo di config.yml" 0 "Initialized wt in" "$ST" init
expect "config valida e nessun residuo" test "$(head -1 "$ST/.git/unison/config.yml")" = "version: 1" -a ! -e "$ST/.git/unison/config.yml.tmp"

section "H. ambiente"
expect "la HOME di prova resta vuota" test -z "$(ls -A "$V/home")"
echo
echo "TOTALE: $N prove, $OKN ok, $((N - OKN)) con problemi"

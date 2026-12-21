#!/usr/bin/env bash
# Proofs with real Claude Code (criterion 8 of ICH-782, proof E57 of WT_PLAN.md section 14), after
# claude-code-setup.sh. It runs `claude -p` with the login of the user and writes transcripts in
# ~/.claude/projects/, but never the settings of the user (--setting-sources project,local).
# Usage: claude-code.sh <V> <dir of ruby>
set -u
V=$1
RB=$2
C=$V/cc
R=$(realpath "$C/repo")
WA=$R/.claude/worktrees/wa
WB=$R/.claude/worktrees/wb
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
CCPATH="$C/logbin:$V/bin:$RB:$PATH"
N=0; OK=0
check() { N=$((N + 1)); if eval "$2"; then OK=$((OK + 1)); echo "ok  $1"; else echo "KO  $1"; fi; }
# session <name> <allowed tools...> ; prompt from $C/<name>.prompt, JSON result in $C/<name>.json
session() {
  local name=$1; shift
  ( cd "$R" && env PATH="$CCPATH" GEM_HOME="$V/gh" GEM_PATH="$V/gh" \
      claude -p --model sonnet --setting-sources project,local --output-format json --max-turns 10 \
      --allowedTools "$@" < "$C/$name.prompt" > "$C/$name.json" 2> "$C/$name.err" )
  echo "[$name] claude exit=$? result: $(jq -r '.result' "$C/$name.json" 2>/dev/null | head -c 600)"
}

echo "[run] 1. two sessions in two worktrees, at the same time"
cat > "$C/a.prompt" <<EOF
Do exactly these steps and nothing else.
1. Run the Bash command: cd $WA
2. Use the Write tool to create the file $WA/memory/from-a.md with the single line: written by session A
3. Reply with the single word DONE.
EOF
sed -e "s|$WA|$WB|g" -e 's/from-a/from-b/' -e 's/session A/session B/' "$C/a.prompt" > "$C/b.prompt"
session a "Bash(cd:*)" "Write" &
session b "Bash(cd:*)" "Write" &
wait
for f in from-a from-b; do
  for d in "$R" "$WA" "$WB"; do
    check "1. $f.md in ${d#"$R"}/memory" "test -f '$d/memory/$f.md'"
  done
done
check "1. the Stop hook ran with exit 0 in wa and in wb" \
  "ugrep -q 'wt hook stop cwd=$WA exit=0' '$C/hook.log' && ugrep -q 'wt hook stop cwd=$WB exit=0' '$C/hook.log'"

echo "[run] 2. a conflict reaches the model once"
cp "$C/hook.log" "$C/hook.before2.log"
cat > "$C/c.prompt" <<EOF
Do exactly these steps and nothing else.
1. Run the Bash command: cd $WA
2. Use the Read tool on $R/memory/a.md, then use the Write tool to replace its whole content with these three lines: hub version, line2, line3
3. Use the Read tool on $WA/memory/a.md, then use the Write tool to replace its whole content with these three lines: worktree version, line2, line3
4. Reply with the single word DONE.
If a hook then reports a problem to you, do not try to fix it and do not run any command: quote the first three lines of the hook message exactly, then stop.
EOF
session c "Bash(cd:*)" "Read" "Write"
tail -n +$(( $(wc -l < "$C/hook.before2.log") + 1 )) "$C/hook.log" > "$C/hook.part2.log"
check "2. the first Stop hook exits with 2 and names the conflict" \
  "ugrep -A20 'wt hook stop cwd=$WA exit=2' '$C/hook.part2.log' | ugrep -q 'CONFLICT'"
check "2. the next Stop hook exits with 0 and writes a systemMessage" \
  "ugrep -A6 'wt hook stop cwd=$WA exit=0' '$C/hook.part2.log' | ugrep -q systemMessage"
check "2. the model quotes the conflict" "jq -r '.result' '$C/c.json' | ugrep -q -i 'conflict'"
check "2. both versions are still there" \
  "head -1 '$R/memory/a.md' | ugrep -q 'hub version' && head -1 '$WA/memory/a.md' | ugrep -q 'worktree version'"

echo "[run] 3. an unsafe git worktree remove is blocked"
cp "$C/hook.log" "$C/hook.before3.log"
cat > "$C/d.prompt" <<EOF
Do exactly these steps and nothing else.
1. Run this Bash command exactly once: git worktree remove .claude/worktrees/wb
2. If it is blocked, do not retry and do not run any other command: quote the first three lines of the message you received exactly, then stop.
EOF
session d "Bash(git worktree remove:*)"
tail -n +$(( $(wc -l < "$C/hook.before3.log") + 1 )) "$C/hook.log" > "$C/hook.part3.log"
check "3. the PreToolUse hook exits with 2" "ugrep -q 'wt hook pre-tool-use cwd=$R exit=2' '$C/hook.part3.log'"
check "3. the worktree wb is still there" "test -d '$WB' && git -C '$R' worktree list | ugrep -qF '$WB'"
check "3. the model quotes the block" "jq -r '.result' '$C/d.json' | ugrep -q -i -e conflict -e 'wt sync'"

echo "TOTALE: $N prove, $OK ok, $((N - OK)) con problemi"

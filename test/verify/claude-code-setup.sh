#!/usr/bin/env bash
# Prepares the repository for the proofs with real Claude Code (criterion 8 of ICH-782), in $V/cc,
# on the gem installed in $V/gh and $V/bin. The hooks go only into .claude/settings.local.json of
# the temporary repository (wt hooks install --local).
# Usage: claude-code-setup.sh <V> <dir of ruby>
set -u
V=$1
RB=$2
C=$V/cc
R=$C/repo
echo "[setup] start in $C"
mkdir -p "$C/logbin"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export PATH="$V/bin:$RB:/usr/bin" GEM_HOME="$V/gh" GEM_PATH="$V/gh"

# The wt that the hooks find first in the PATH: it logs every call, then runs the installed wt.
cat > "$C/logbin/wt" <<EOF
#!/bin/sh
in=\$(cat)
n=\$(date +%s%N)
printf '%s' "\$in" | "$V/bin/wt" "\$@" > "$C/out.\$n" 2> "$C/err.\$n"
code=\$?
{
  echo "=== \$(date +%T) wt \$* cwd=\$(pwd) exit=\$code"
  echo "stdin: \$in"
  echo "stdout:"; cat "$C/out.\$n"
  echo "stderr:"; cat "$C/err.\$n"
} >> "$C/hook.log"
cat "$C/out.\$n"; cat "$C/err.\$n" >&2
rm -f "$C/out.\$n" "$C/err.\$n"
exit \$code
EOF
chmod +x "$C/logbin/wt"

git init -q -b master "$R"
git -C "$R" -c user.name=v -c user.email=v@e commit -q --allow-empty -m init
mkdir -p "$R/memory"
printf '# hub\n' > "$R/CLAUDE.md"
printf 'h\n' > "$R/handoff.md"
printf 'line1\nline2\nline3\n' > "$R/memory/a.md"
( cd "$R" && wt init ) || { echo "[setup] FAIL wt init"; exit 1; }
for t in wa wb; do
  ( cd "$R" && git worktree add -q -b "$t" ".claude/worktrees/$t" ) 2>&1 | sed 's/^/  /'
done
( cd "$R" && wt sync --all ) | sed 's/^/  /'
( cd "$R" && wt hooks install --local ) | sed 's/^/  /'
echo "[setup] hooks in .claude/settings.local.json:"
ugrep -o '"command": *"[^"]*"' "$R/.claude/settings.local.json" | sed 's/^/  /'
( cd "$R" && wt list ) | sed 's/^/  /'
echo "[setup] PASS"

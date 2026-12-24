#!/usr/bin/env bash
# Prepares the repository of one tape and records it. Runs only inside the sandbox of record.sh.
set -euo pipefail

name=$1
auth=.claude/worktrees/auth
export HOME=/tmp/home GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME/.local/bin" /tmp/acme/memory
ln -s "$(command -v wt)" "$HOME/.local/bin/wt"
export PATH="$HOME/.local/bin:$PATH"
git config --global user.name demo
git config --global user.email demo@example.com
git config --global init.defaultBranch main

cd /tmp/acme
git init -q
echo '# acme' > README.md
git add README.md
git commit -qm 'Initial commit'
echo '# Rules' > CLAUDE.md
echo '# Handoff' > handoff.md
echo '# Decisions' > memory/decisions.md

ready() {
  wt init
  git worktree add -q "$auth" -b auth
}

conflict() {
  ready
  echo '- next: write the docs' >> handoff.md
  echo '- next: write the tests' >> "$auth/handoff.md"
}

scene() {
  case $name in
    overview | init) ;;
    attach)
      git worktree add -q "$auth" -b auth
      wt init
      ;;
    track)
      ready
      mkdir -p .claude/skills/review
      echo '# Review' > .claude/skills/review/SKILL.md
      ;;
    list)
      ready
      git worktree add -q .claude/worktrees/search -b search
      ;;
    log)
      ready
      echo '- next: write the tests' >> "$auth/handoff.md"
      wt sync --all
      echo '- next: open the PR' >> handoff.md
      wt sync --all
      ;;
    compact)
      ready
      for step in {1..12}; do
        echo "- step $step" >> handoff.md
        wt sync --all
      done
      ;;
    conflicts) conflict ;;
    diff | resolve)
      conflict
      wt sync --all || (($? == 10))
      printf '# Handoff\n- next: write the docs\n- next: write the tests\n' > "$auth/merged.md"
      ;;
    *) ready ;;
  esac
}

scene > /tmp/scene.log 2>&1 || { cat /tmp/scene.log; exit 1; }
[[ $name == resolve ]] && cd "$auth"

export PS1='\[\e[1;34m\]\W\[\e[0m\] \[\e[31m\]❯\[\e[0m\] '
# Source in a tape is relative to the current directory.
sed 's#^Source #Source /tmp/tapes/#' "/tmp/tapes/$name.tape" > /tmp/current.tape
/tmp/evp --output "/tmp/out/$name.svg" /tmp/current.tape > /tmp/evp.log 2>&1 || { tail -5 /tmp/evp.log; exit 1; }
echo "recorded $name.svg"

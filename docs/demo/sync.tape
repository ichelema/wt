Source common.tape
Set Cols 94
Set Rows 15

Sleep 800ms
Type "echo '- use JWT' >> memory/decisions.md"
Enter
Sleep 0.8s

Type "echo '- next: write the tests' >> .claude/worktrees/auth/handoff.md"
Enter
Sleep 0.8s

Type "wt sync --dry-run"
Enter
Sleep 3.5s

Type "wt sync --all"
Enter
Sleep 2.5s

Type "cat handoff.md"
Enter
Sleep 1.5s

Type "cat .claude/worktrees/auth/memory/decisions.md"
Enter
Sleep 4s

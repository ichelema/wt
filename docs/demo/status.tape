Source common.tape
Set Cols 94
Set Rows 11

Sleep 800ms
Type "echo '- next: write the tests' >> .claude/worktrees/auth/handoff.md"
Enter
Sleep 0.8s

Type "wt status"
Enter
Sleep 3.5s

Type "wt sync --all"
Enter
Sleep 2.5s

Type "wt status"
Enter
Sleep 4s

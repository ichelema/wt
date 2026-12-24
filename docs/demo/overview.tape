Source common.tape
Set Cols 94
Set Rows 17

Sleep 800ms
Type "wt init"
Enter
Sleep 2s

Type "git worktree add -q .claude/worktrees/auth -b auth"
Enter
Sleep 2.5s

Type "ls .claude/worktrees/auth"
Enter
Sleep 2s

Type "echo '- next: write the tests' >> .claude/worktrees/auth/handoff.md"
Enter
Sleep 0.8s

Type "wt sync --all"
Enter
Sleep 2.5s

Type "cat handoff.md"
Enter
Sleep 4s

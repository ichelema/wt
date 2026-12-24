Source common.tape
Set Cols 94
Set Rows 11

Sleep 800ms
Type "echo '- next: write the tests' >> .claude/worktrees/auth/handoff.md"
Enter
Sleep 0.8s

Type "wt remove .claude/worktrees/auth"
Enter
Sleep 2.5s

Type "cat handoff.md"
Enter
Sleep 2s

Type "git worktree list"
Enter
Sleep 4s

Source common.tape
Set Cols 112
Set Rows 11

Sleep 800ms
Type "wt untrack handoff.md"
Enter
Sleep 4s

Type "ls handoff.md .claude/worktrees/auth/handoff.md"
Enter
Sleep 2.5s

Type "wt tracked"
Enter
Sleep 4s

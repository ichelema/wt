Source common.tape
Set Cols 94
Set Rows 9

Sleep 800ms
Type "wt track .claude/skills"
Enter
Sleep 2.5s

Type "wt sync --all"
Enter
Sleep 2.5s

Type "ls .claude/worktrees/auth/.claude/skills"
Enter
Sleep 4s

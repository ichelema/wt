Source common.tape
Set Cols 106
Set Rows 21

Sleep 800ms
Type "wt resolve handoff.md --manual"
Enter
Sleep 4s

Type "cat merged.md"
Enter
Sleep 2.5s

Type "wt resolve handoff.md --apply merged.md"
Enter
Sleep 5s

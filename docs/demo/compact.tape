Source common.tape
Set Cols 94
Set Rows 7

Sleep 800ms
Type "wt log handoff.md | grep -c SAVED"
Enter
Sleep 2s

Type "wt compact"
Enter
Sleep 3s

Type "wt log handoff.md | grep -c SAVED"
Enter
Sleep 4s

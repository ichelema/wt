Source common.tape
Set Cols 94
Set Rows 11

Sleep 800ms
Type "wt hooks install --local"
Enter
Sleep 3s

Type "grep wt .claude/settings.local.json"
Enter
Sleep 5s

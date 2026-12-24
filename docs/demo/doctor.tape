Source common.tape
Set Cols 94
Set Rows 20

Sleep 800ms
Type "wt doctor"
Enter
Sleep 4s

Type "wt hooks install"
Enter
Sleep 2.5s

Type "wt doctor | tail -2"
Enter
Sleep 4s

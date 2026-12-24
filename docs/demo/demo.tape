# Recorded by record.sh with evp (https://github.com/HalFrgrd/evp): VHS tapes on libghostty.
Set Shell bash --norc --noprofile
Set Theme { "name": "Nightfox", "background": "#101722", "foreground": "#cdcecf", "cursor": "#f0654c", "selection": "#2b3b51", "black": "#393b44", "red": "#c94f6d", "green": "#81b29a", "yellow": "#dbc074", "blue": "#719cd6", "magenta": "#9d79d6", "cyan": "#63cdcf", "white": "#dfdfe0", "brightBlack": "#575860", "brightRed": "#d16983", "brightGreen": "#8ebaa4", "brightYellow": "#e0c989", "brightBlue": "#86abdc", "brightMagenta": "#baa1e2", "brightCyan": "#7ad5d6", "brightWhite": "#e4e4e5" }
Set FontSize 17
Set LineHeight 1.3
Set Width 1040
Set Height 560
Set Padding 24
Set TypingSpeed 45ms

Sleep 800ms
Type "wt init"
Enter
Sleep 2s

Type "git worktree add -q .claude/worktrees/feature -b feature"
Enter
Sleep 2500ms

Type "ls .claude/worktrees/feature"
Enter
Sleep 2s

Type "echo 'Next: write the tests' >> .claude/worktrees/feature/handoff.md"
Enter
Sleep 800ms

Type "wt sync --all"
Enter
Sleep 2500ms

Type "cat handoff.md"
Enter
Sleep 4s

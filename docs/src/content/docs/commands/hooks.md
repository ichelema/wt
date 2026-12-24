---
title: wt hooks
description: "Write the hooks of Claude Code that run wt for you."
---

Write the hooks of Claude Code that run wt for you.

<figure>

![wt hooks install --local adds the SessionStart, PreToolUse and Stop hooks, and the settings file runs wt hook for each of them.](../../../assets/demos/hooks.svg)

<figcaption>Three hooks, for this repository only</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt hooks install           # For every repository, in ~/.claude/settings.json
wt hooks install --local   # For this repository, in .claude/settings.local.json
```

</div>

It keeps your other settings and hooks. What each hook does is in [Hooks](../../hooks/).

---
title: wt doctor
description: "Check Git, Unison, the configuration, the hooks and the wt in the PATH."
---

Check Git, Unison, the configuration, the hooks and the `wt` in the `PATH`. The gem also checks Ruby.

<figure>

![wt doctor lists its checks with one warning about the Claude Code hooks, wt hooks install adds them, and the warning is gone.](../../../assets/demos/doctor.svg)

<figcaption>A warning says which command fixes it</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt doctor          # Check the current repository
wt doctor --json   # The same checks, as JSON
```

</div>

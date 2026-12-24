---
title: wt init
description: "Set up wt in a repository: the configuration, the Git exclusions and the post-checkout hook."
---

Set up wt in a repository: the configuration, the Git exclusions and the `post-checkout` hook.

<figure>

![wt init prints the shared paths and the installed hook, wt tracked lists the paths, and git status shows nothing.](../../../assets/demos/init.svg)

<figcaption>One command, and Git stops showing the shared files</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt init   # Set up the current repository
```

</div>

Run it again after an upgrade of wt, or after a change by hand in `config.yml`. It never changes an
existing configuration.

When Git tracks a shared path, wt writes nothing and exits with `20`. Take the path out of Git first,
with `git rm -r --cached -- <path>` and a commit.

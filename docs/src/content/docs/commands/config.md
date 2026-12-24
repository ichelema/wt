---
title: wt config
description: "Show, change or check the configuration of the repository."
---

Show, change or check the configuration of the repository.

<figure>

![wt config show prints the configuration, and wt config validate says that it is valid.](../../../assets/demos/config.svg)

<figcaption>The values in use, and a check of the shared paths</figcaption>
</figure>

## Examples

<div class="wt-examples">

```sh
wt config show       # Print the values in use
wt config edit       # Open the configuration in the editor of Git
wt config validate   # Check the file and the shared paths
```

</div>

`edit` saves only a valid text. Otherwise the configuration does not change, and the next
`wt config edit` opens your draft again. The keys are in [Configuration](../../configuration/).

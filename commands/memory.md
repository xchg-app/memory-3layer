---
description: Memory controls: status of memory, sync and hooks, and a rebuild of the search index.
---

# /memory

`/memory` or `/memory status`: how memory is doing on this machine.
`/memory refresh`: rebuild the search index now.

## How to execute

1. **status**: run `memory-3layer sync status` and `memory-3layer hooks`. When `qmd` is installed, also `qmd status`. Report briefly: each storage and whether it is in sync, what the hooks did in the last 7 days, and every `degraded` or `failed` run with what its note says.

2. **refresh**: run `memory-3layer refresh`, and `qmd embed` too when `qmd` is installed. Report the counts it prints.

If `qmd` is not on `PATH` on Windows (Git Bash), prepend:
```bash
export PATH="/c/Program Files/nodejs:/c/Users/$USERNAME/AppData/Roaming/npm:$PATH"
```

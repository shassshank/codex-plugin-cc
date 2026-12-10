---
description: Show all /cdx:* commands, flags and exit codes
allowed-tools: Bash(bash:*)
---

Run the wrapper's help branch, then print its stdout verbatim as a fenced
code block in your text response. Do not paraphrase, reorder, or summarize:
the wrapper is the authoritative source for the command list and flags.
The output MUST appear as readable text in the reply; a collapsed tool
result is not enough.

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" help
```

After the Bash call completes, copy the full stdout into your response inside
a ``` code block.

---
description: Explain all /cdx:* commands, when to use each, flags and available models; or one command in detail
argument-hint: "[setup | ask | delegate | research | review | image | models | usage | status | cleanup]"
allowed-tools: Bash(bash:*)
---

The user's request:

```
$ARGUMENTS
```

If the request names one command, pass just that name to the wrapper's help
branch; otherwise pass nothing. Then print its stdout verbatim as a fenced
code block in your text response. Do not paraphrase, reorder, or summarize:
the wrapper is the authoritative source for the command list, flags and models.
The output MUST appear as readable text in the reply; a collapsed tool
result is not enough.

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" help [<command>]
```

After the Bash call completes, copy the full stdout into your response inside
a ``` code block.

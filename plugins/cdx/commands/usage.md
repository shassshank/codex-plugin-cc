---
description: Show the remaining Codex quota (5-hour and weekly limits) and when it resets
allowed-tools: Bash(bash:*)
---

Run:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" usage
```

Copy its stdout into your reply inside a ``` code block, verbatim. It lists
what is left of each usage window of the signed-in ChatGPT account, the reset
times, and credits if there are any. No model is called, so it costs no quota.

- API-key sign-ins have no such limits; the wrapper says so. Relay that.
- If a window is nearly used up, say so in one line and suggest waiting for
  the reset, or a lighter model or effort (`/cdx:models`).
- On exit code `3`, relay the `[codex] error:` line.

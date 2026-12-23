---
description: List the Codex models available to this account, with descriptions and supported reasoning-effort levels
argument-hint: "[--all]"
allowed-tools: Bash(bash:*)
---

Run the wrapper's models branch (add `--all` only if the user asked for
hidden/legacy models), then print its stdout verbatim as a fenced code block
in your text response. Do not paraphrase, reorder, or summarize. The output
MUST appear as readable text in the reply; a collapsed tool result is not
enough.

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" models [--all]
```

The list comes live from `codex debug models` (Codex's own catalog for the
signed-in account): slug, display name, effort levels (`*` marks each
model's default) and Codex's description. `(current)` marks the model set in
`~/.codex/config.toml`. Retirement dates and
replacements, if any, are listed below the table.

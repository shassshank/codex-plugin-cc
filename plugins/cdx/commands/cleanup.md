---
description: Remove this session's finished Codex run records (optionally stop running runs or archive their threads)
argument-hint: "[--stop] [--all] [--archive] [<thread-id or run-id>...]"
allowed-tools: Bash(bash:*)
---

Clean up the Codex runs this Claude session started, once you are done with
them. Run, passing only the flags and ids the user gave (none by default):

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" cleanup [--stop] [--all] [--archive] [<id>...]
```

The user's request:

```
$ARGUMENTS
```

What it does:

- Default: deletes the progress logs and status records (what `/cdx:status`
  shows) of **finished** runs started by this Claude session. Running runs
  are kept. Codex's own threads are untouched, so `--thread <id>` follow-ups
  keep working.
- `--stop`: also ends this session's still-running Codex runs. Only when the
  user asked, or for a run you started and no longer need.
- `--all`: also removes finished runs from other or earlier Claude
  sessions. Only when the user asks.
- `--archive`: also archives the removed runs' Codex threads
  (`codex archive <id>`, reversible with `codex unarchive`). Only when the
  user asks.
- Ids: clean up just those runs (thread id or run id).

Relay the wrapper's output in one or two lines.

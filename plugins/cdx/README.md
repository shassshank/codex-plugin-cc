# cdx (Claude Code plugin payload)

This directory is the actual Claude Code plugin. For install instructions and
full usage, see the [repo-level README](../../README.md).

```bash
claude plugin marketplace add shassshank/codex-plugin-cc
claude plugin install cdx@codex-plugin-cc
```

## Layout

- `commands/`: the slash commands `/cdx:setup`, `/cdx:ask`, `/cdx:delegate`,
  `/cdx:research`, `/cdx:review`, `/cdx:image`, `/cdx:models`,
  `/cdx:usage`, `/cdx:status`, `/cdx:cleanup`, `/cdx:help`.
- `agents/runner.md`: the `cdx:runner` subagent (thin forwarder around the
  Codex CLI, runs on haiku).
- `skills/codex-cli/`: internal runtime skill, used only inside
  `cdx:runner`.
- `skills/usage-guide/`: when to use which command, model and flag.
- `scripts/cdx-run.sh`: the bash wrapper. It locates `codex`, checks sign-in,
  builds `codex exec` / `exec resume` / `exec fork` / `exec review`
  invocations, enforces timeouts, and implements `status` and `cleanup`.
- `scripts/cdx-stream.py`: parses `codex exec --json` events: early thread
  id, per-run progress log and status file, edited-file detection, final
  reply and `[codex] summary:` line.
- `scripts/cdx-models.py`: formats `codex debug models` for `/cdx:models`.
- `scripts/cdx-usage.py`: reads the account quota from `codex app-server` for
  `/cdx:usage`.
- `hooks/hooks.json`: two SessionStart hooks, `scripts/check-update.sh` (update
  notice) and `scripts/session-guide.sh` (injects a compact usage guide).

## Why `cdx`

OpenAI's official Codex plugin for Claude Code uses the `codex` name and the
`/codex:*` commands. This plugin uses `cdx` so both can be installed side by
side.

---
name: codex-cli
description: Internal runtime contract for invoking the OpenAI Codex CLI (`codex`) from the `cdx:runner` subagent. Not user-invocable.
user-invocable: false
---

# Codex CLI runtime

Use this skill only inside the `cdx:runner` subagent.

## Primary helper

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" delegate|research|ask [flags...] <<'PROMPT_EOF2'
<prompt>
PROMPT_EOF2
```

The wrapper:

- Locates `codex` in `PATH`, `~/.local/bin`, Homebrew or npm-global bins.
- Checks sign-in with `codex login status` (ChatGPT account or API key).
- Runs `codex exec --json` headless: approvals off
  (`approval_policy="never"`, unless `--approve-for-me` is given), sandbox set per subcommand:
  `ask`/`research`/`review`/`image` read-only, `delegate` workspace-write.
- Reads the prompt from stdin and passes it to Codex as `-`.
- `--thread <id>` → `codex exec resume <id>`; `--fork <id>` →
  `codex exec fork <id>`.
- Prints `[codex] thread: <id> (started)` on stderr at launch, keeps a
  per-run progress log (read by `/cdx:status`), then prints the final
  reply, a `[codex] thread: <id>` line and an `[codex] summary:` line on
  stderr (to-do steps, tool calls, edited files from a before/after git
  snapshot, time, tokens).

## Rules of engagement

One wrapper call per task. The subagent is a forwarder, not an orchestrator:
keep the user's task text intact and let Codex do the work. Strip flags that
belong to the parent slash command (`--background`); pass the rest to the
wrapper.

## Flags

- `--model <slug>`: see `cdx-run.sh models` for the live catalog.
- `--effort <low|medium|high|xhigh|max|ultra|persistent>`: reasoning effort.
- `--thread <id>` / `--fork <id>`: continue / branch a thread.
- `--plan`: read-only, plan-only run; carry it out with
  `--thread <id> proceed`.
- `--sandbox <read-only|workspace-write|danger-full-access>`: the last
  only when the user asked.
- `--search`: live web search (`research` turns it on);
  `--web-search <disabled|cached|indexed|live>` picks another mode.
- `--fast` / `--service-tier <tier>`, `--verbosity <low|medium|high>`,
  `--reasoning-summary <auto|concise|detailed|none>`.
- `--approve-for-me`: requests to leave the sandbox go to Codex's automatic
  reviewer (`delegate`, codex 0.180+). Only when the user asked.
- `--no-subagents`: new threads only, codex 0.180+.
- `--image <file>`: attach images (repeatable).
- `--json-schema '<schema>'|<file>`: structured final reply
  (`--output-schema`); printed pretty.
- `--add-dir <dir>`, `--profile <name>`: new threads only.
- `--cd <dir>`, `--timeout <dur>` (90s / 15m / 2h; 0 = none),
  `--worktree`, `--ephemeral`, `--oss`, `-c key=value`.
- Unknown flags are passed through to `codex exec`.

## What this skill does NOT do

- Does not install or sign in to `codex`. That is `/cdx:setup`'s job.
- Does not retry, summarize, or post-process Codex's output.
- Does not read files, run `git`, or make HTTP calls outside the wrapper.

## Error handling

If the wrapper exits non-zero, return its stderr verbatim. Exit codes:

- `127`: `codex` not found.
- `1`: not signed in, or no changes to review.
- `3`: Codex error. The turn failed (`[codex] error:` on stderr), the
  model was unavailable, or the run ended without a result (resume it with
  `--thread <id>` from the `(started)` line).
- `124`: `--timeout` hit; the reply is partial. Follow up with
  `--thread <id>` or retry with a longer timeout.
- `64`: bad usage of the wrapper itself (empty prompt, bad flag value).

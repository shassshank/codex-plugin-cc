---
description: Delegate a coding task to Codex through the cdx:runner subagent; Codex edits files in a workspace-write sandbox
argument-hint: "[--background] [--plan] [--model <slug>] [--effort <level>] [--thread <id>] [--worktree] <task description>"
allowed-tools: Agent, Bash(bash:*)
---

Hand the user's task to the `cdx:runner` subagent
(`subagent_type: "cdx:runner"`).

Raw user request:
$ARGUMENTS

## Models available right now

!`bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" models --brief`

Use only a model from this list, with an effort level listed for it. If the
user asks for one that isn't there, tell them and suggest the closest match.
Without a request for a model or effort, omit both flags.

## Routing rules

- If the request contains `--background`, launch the subagent with
  `run_in_background: true` and strip `--background` from the forwarded
  prompt. Otherwise run it in the foreground.
- Keep every other leading flag (`--model`, `--effort`, `--thread`, `--fork`,
  `--plan`, `--sandbox`, `--search`, `--image`, `--json-schema`, `--add-dir`,
  `--cd`, `--profile`, `--timeout`, `--worktree`, `--ephemeral`, `--oss`,
  `-c key=value`, `--fast`, `--service-tier <tier>`, `--verbosity <low|medium|high>`,
  `--reasoning-summary <mode>`, `--web-search <mode>`, `--approve-for-me`,
  `--no-subagents`)
  at the front of the prompt text; the runner passes them to
  the wrapper.
- To follow up on earlier Codex work ("now also…", "fix what you found"),
  put `--thread <id>` from that run's `[codex] thread:` line at the front.
  Codex resumes with its full history; don't re-send the context.

## What Codex may do

- Default sandbox `workspace-write`: Codex edits files in the project and
  runs commands without asking (approvals are off headlessly). Network
  access inside the sandbox is off unless the user's Codex config enables it.
- `--plan`: read-only, plan-only run. Show the plan; once the user approves,
  delegate again with `--thread <id> proceed`.
- `--worktree`: Codex works in a new git worktree, created from the last
  commit, instead of the checkout. Uncommitted changes are not copied there.
  The output has a `[codex] worktree: <path>` line: keep it, so the user can
  find and merge the work. `--thread` follow-ups stay in that worktree.
- `--approve-for-me`: Codex may ask to run a command outside the sandbox
  (for example, one that needs the network) and its automatic reviewer
  decides, with no human in the loop. Only when the user explicitly asks;
  needs codex 0.180 or newer.
- `--sandbox danger-full-access`: only when the user explicitly asks.

## Response style

Return the subagent's output verbatim, with no commentary before or after. Keep
the `[codex] thread:` line and the `[codex] summary:` line (steps, tool
calls, edited files, time, tokens); use the summary's `edited:` list rather
than asking Codex what it changed.

- While a `--background` delegation runs, check on it with `/cdx:status`
  instead of starting a second copy.
- Once the delegated work is finished and relayed, run `/cdx:cleanup`.

If the user did not supply a task, ask what they would like Codex to do.

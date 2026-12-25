---
name: usage-guide
description: Use when deciding whether to delegate a task to the cdx plugin (OpenAI Codex CLI) instead of handling it directly, when picking which /cdx command, model, or flag (--effort, --thread, --fork, --plan, --sandbox, --search, --base, --commit, --json-schema, --timeout) to use, when checking on a running or background Codex task (/cdx:status), or when finishing Codex work and cleaning up (/cdx:cleanup).
---

# cdx Usage Guide

Decision aid for delegating tasks from Claude Code to the OpenAI Codex CLI
(`codex`) through the `cdx` plugin.

## When to reach for Codex
- **Independent code review**: `/cdx:review` runs Codex's own reviewer on the local diff, a branch (`--base main`) or a commit (`--commit <sha>`) for a second opinion from another model family before committing.
- **Self-contained coding tasks**: `/cdx:delegate` for a well-specified fix, refactor or feature, optionally `--background` so this session keeps working, or `--worktree` to keep it off the checkout.
- **Second opinions on hard problems**: `/cdx:ask --effort high` for debugging hypotheses or design checks; `--fork <id>` to try an alternative approach without disturbing the original thread.
- **Research with sources**: `/cdx:research` (live web search, read-only, effort high).
- **Image generation**: `/cdx:image` for assets, icons and mockups (`--output` to place it in the project, `--ref` to edit an existing image).
- **Screenshots and visuals**: attach them with `--image <file>`.

## When NOT to delegate
- **Trivial edits & quick lookups**: faster to do directly than to pay the CLI handoff.
- **Tasks that depend on this conversation**: Codex cannot see it; keep such tasks here, or state the context in a few lines.
- **Tight back-and-forth steering**: stays in the main session.

## Follow-ups and forks
Every run ends with `[codex] thread: <id>`. Pass `--thread <id>` to continue that thread with its full history ("now also fix the tests"). Pass `--fork <id>` to branch a copy and try something different; the original thread stays as it was.

## Sandbox and edits
- `/cdx:ask`, `/cdx:research`, `/cdx:review`, `/cdx:image`: **read-only sandbox**. Codex can read and run read-only commands, but cannot modify files.
- `/cdx:delegate`: **workspace-write**. Codex edits the project and runs commands without asking (approvals are off headlessly).
- User wants to approve first: `/cdx:delegate --plan …`, show the plan, then `/cdx:delegate --thread <id> proceed`.
- User wants Codex to fix what a review found: `/cdx:delegate --thread <review id> fix what you found`.
- `--sandbox danger-full-access` and `--dangerously-bypass-approvals-and-sandbox`: only on explicit user request.

## Command-to-task mapping
| Command | Task shape |
| :--- | :--- |
| `/cdx:ask` | One-shot Q&A, explanations, quick second opinions. Read-only. |
| `/cdx:delegate` | Discrete coding / refactor / debugging tasks Codex carries out (workspace-write). |
| `/cdx:research` | Investigations needing current sources (web search, read-only, effort high). |
| `/cdx:review` | Codex's code review: uncommitted (default), `--base <branch>`, `--commit <sha>`; optional focus text. |
| `/cdx:image` | Generated images via Codex's image_generation tool. |
| `/cdx:models` | Live model catalog with descriptions and effort levels. |
| `/cdx:usage` | Remaining 5-hour and weekly quota with reset times. Costs no quota. |
| `/cdx:status` | Progress of running/recent runs; `/cdx:status <id>` for one run's log. |
| `/cdx:cleanup` | Remove this session's finished run records (`--archive` also archives the Codex threads). |
| `/cdx:help [command]` | All commands, flags, exit codes and models, or one command in detail. |

## Model and effort
Before choosing a model or effort level, get the live list (about 0.1s):

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" models --brief
```

Use only models and effort levels it shows. The `/cdx:*` commands that take `--model` load this list themselves. Omit `--model` to use the user's configured default. Rough guide (check the catalog's descriptions):
- **Fast/cheap, easy tasks**: the `*-luna` models.
- **Everyday coding**: the newest `*-sol` model.
- **Hardest problems**: the newest `*-astra` model with `--effort high` or above.
- **Visual understanding / screenshots**: the `*-terra` models.
- `--effort low` for lookups and trivial edits; `high`/`xhigh` for debugging, architecture, research and reviews of risky code; `max`/`ultra` only for genuinely hard problems. `persistent` (newest astra) can keep working for a very long time: only when the user asks, with `--background` and a `--timeout`. Each model lists the levels it supports.

## Flag-selection rules
| Situation | Use | Avoid |
| :--- | :--- | :--- |
| Follow-up on earlier Codex work | `--thread <id>` from the last `[codex] thread:` line | re-sending context; `codex resume --last` (could pick the user's own session) |
| Try a different approach without losing the first | `--fork <id>` | starting over |
| "Plan first, don't edit yet" | `--plan`, then `--thread <id> proceed` | prompt wording alone |
| Needs current information from the web | `--search` (on by default in research) | n/a |
| User wants a faster run and accepts higher usage | `--fast` | a weaker model |
| Shorter or longer replies | `--verbosity low` / `high` | n/a |
| User wants Codex to get past sandbox limits (network installs) without full access | `--approve-for-me` on delegate, only on explicit request | `--sandbox danger-full-access` |
| Unsure whether enough quota is left for a big job | `/cdx:usage` | finding out from a failed run |
| Machine-readable output, reviews included | `--json-schema '<object schema>'` | parsing free text |
| Task needs another writable directory | `--add-dir <path>` (new threads only) | n/a |
| Keep edits off the current checkout | `--worktree`; relay the `[codex] worktree: <path>` line | n/a |
| Bound a long run | `--timeout 20m` (review defaults to 15m, image 10m) | n/a |
| Review a branch or one commit | `--base main` / `--commit <sha>` | n/a |
| Long task, user wants to keep working | `--background` on delegate/research | blocking |
| How is the background task going? | `/cdx:status` | starting a second copy |
| Done with Codex for the task | `/cdx:cleanup` | leaving records behind |

## Token efficiency
- Reuse threads with `--thread <id>`; never re-send what Codex already has.
- Point Codex at files by path; it reads the repo. Don't paste files or diffs (`/cdx:review` collects the diff itself).
- Ask for compact output (a short summary, a list of changed files, or `--json-schema`). Codex's whole reply is relayed into this conversation.
- Match model and effort to the task.
- The `cdx:runner` subagent runs on `haiku` because it only forwards one wrapper call.

## Cleaning up
When the Codex work for a task is finished and relayed, run `/cdx:cleanup` without waiting to be asked. It deletes only finished runs started by this Claude session. End a background run you no longer need with `/cdx:cleanup --stop <id>`. Codex's threads remain, so `--thread <id>` still works (unless `--archive` was used).

## Handling results
- Relay Codex's output verbatim, including the `[codex] thread:` line. Use the `[codex] summary:` line's `edited:` list instead of asking Codex what changed.
- Exit `3`: Codex error. Relay the `[codex] error:` line; for a usage-limit error run `/cdx:usage`; otherwise retry once or suggest another `--model`.
- Exit `124`: timeout, partial reply. Continue with `--thread <id>` or a longer `--timeout`.
- Exit `1` "not authenticated" or `127`: tell the user to run `/cdx:setup`.
- `[codex] warning:` lines are Codex's own notices (e.g. config warnings); mention them only if relevant.

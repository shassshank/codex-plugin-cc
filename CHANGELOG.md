# Changelog

## 1.0.0 (2026-12-23)

Updated for codex-cli 0.180.0. Codex 0.175.0 and newer still work.

- Effort, web search and the new settings below use Codex's own flags on
  0.180.0 and newer, which ends the "`-c/--config` … is deprecated" warnings.
  Older versions still get `-c` overrides.
- New flags: `--fast` / `--service-tier`, `--verbosity`,
  `--reasoning-summary`, `--web-search <mode>` and `--effort persistent`.
  `--no-subagents` (passed through to Codex) is now documented.
- New `--approve-for-me` for `/cdx:delegate`: requests to run a command
  outside the sandbox go to Codex's automatic reviewer. Off by default;
  approvals stay off without it.
- `/cdx:status` logs and the `[codex] summary:` line understand the events
  added in Codex 0.178 to 0.180: tools and subagent actions appear by name,
  progress of long MCP calls is logged, and shell commands run through
  Codex's `exec` tool are no longer counted twice.
- `/cdx:models` shows the retirement date and replacement of listed models,
  and of your configured model even when Codex hides it.
- Claude sees the models your account can use, with their effort levels, each
  time `/cdx:ask`, `delegate`, `research`, `review` or `image` is used, and at
  session start (from Codex's cached list).
- `/cdx:help` now says which command fits which job and lists the available
  models; `/cdx:help <command>` gives details and examples for one command.
- `-c model_reasoning_effort=…` and `-c web_search=…` override the defaults
  of `/cdx:research`.

## 0.1.1 (2026-12-10)

- The `[codex] summary:` line no longer lists Python bytecode
  (`__pycache__/`, `*.pyc`), `.pytest_cache/` or `.DS_Store` as edited files
  in repos that don't gitignore them.
- Plainer wording in the README, command docs, skills and landing page.

## 0.1.0 (2026-12-10)

First release of `codex-plugin-cc`: a Claude Code plugin (`cdx`) for the
OpenAI Codex CLI. Tested with codex-cli 0.175.0.

- Commands: `/cdx:setup`, `/cdx:ask`, `/cdx:delegate`, `/cdx:research`,
  `/cdx:review`, `/cdx:image`, `/cdx:models`, `/cdx:status`,
  `/cdx:cleanup`, `/cdx:help`, plus the `cdx:runner` subagent.
- Headless `codex exec --json` runs with sandbox per command: read-only for
  ask / research / review / image, workspace-write for delegate.
- Follow-ups with `--thread <id>` (`codex exec resume`) and branches with
  `--fork <id>` (`codex exec fork`).
- `--plan` (read-only, plan-only run), `--search` (live web search),
  `--image` (attach images), `--json-schema` (`--output-schema`),
  `--timeout`, `--worktree`, `--profile`, `--oss`, `-c` overrides; other
  `codex exec` flags pass through.
- `/cdx:review` uses Codex's native reviewer: uncommitted changes,
  `--base <branch>` or `--commit <sha>`, with optional focus text.
- `/cdx:image` uses Codex's image_generation tool; `--output` copies (and
  converts) the result, `--ref` attaches an image to edit.
- `/cdx:models` reads the live catalog from `codex debug models`.
- Progress: `[codex] thread: <id> (started)` at launch, per-run logs for
  `/cdx:status`, and a `[codex] summary:` line with to-do steps, tool calls,
  edited files (from a before/after git snapshot), time and tokens.
- `/cdx:cleanup --archive` also archives the Codex threads.
- SessionStart hooks: update notice and a compact usage guide.

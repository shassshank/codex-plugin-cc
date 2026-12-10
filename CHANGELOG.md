# Changelog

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

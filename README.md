# codex-plugin-cc

<p align="center">
  <img src="assets/hero.gif" width="100%" alt="cdx in Claude Code: /cdx:ask, /cdx:delegate and /cdx:review hand work to the Codex CLI, and each run ends with a [codex] thread line to follow up on and a [codex] summary of steps, tool calls, edited files, time and tokens. All 11 /cdx:* commands listed alongside." />
</p>

A Claude Code plugin that gives Claude the OpenAI **Codex CLI** (`codex`) as a
tool: ask Codex questions, delegate coding tasks, run Codex's code review,
research with live web search, and generate images, all from inside Claude
Code.

The plugin is called **`cdx`**, so its commands are `/cdx:*`. That keeps it
installable next to OpenAI's official Codex plugin, which uses `/codex:*`.

No Node runtime and no broker: plain Bash plus two small Python scripts
around `codex exec --json`.

## Requirements

- [Claude Code](https://docs.claude.com/en/docs/claude-code)
- Codex CLI 0.175.0 or newer (0.180.0 recommended): `npm install -g @openai/codex`
  (or `brew install --cask codex`)
- Signed in: `codex login` (ChatGPT account) or
  `printenv OPENAI_API_KEY | codex login --with-api-key`
- `python3` (preinstalled on macOS and most Linux distributions)

## Install

```bash
claude plugin marketplace add shassshank/codex-plugin-cc
claude plugin install cdx@codex-plugin-cc
```

Restart Claude Code, then run `/cdx:setup` to check the install and sign-in.

## Commands

| Command | What it does |
| :--- | :--- |
| `/cdx:setup` | Checks that `codex` is installed and signed in; offers to install it. |
| `/cdx:ask <prompt>` | One-shot question. Read-only sandbox. |
| `/cdx:delegate <task>` | Hands a task to the `cdx:runner` subagent; Codex edits files in a workspace-write sandbox. `--background`, `--plan`, `--worktree`. |
| `/cdx:research <topic>` | Research with live web search, read-only, effort high; answer in Background / Key findings / Caveats / Sources. |
| `/cdx:review [focus]` | Codex's own code review of uncommitted changes, `--base <branch>` or `--commit <sha>`. Read-only. |
| `/cdx:image <description>` | Image generation with Codex's image_generation tool. `--output <path>` copies and converts; `--ref <image>` edits an image. |
| `/cdx:models` | Live model catalog (`codex debug models`) with descriptions and effort levels. Claude also gets this list whenever it uses a command that takes `--model`. |
| `/cdx:usage` | What is left of your 5-hour and weekly Codex limits, and when they reset. Costs no quota. |
| `/cdx:status [id]` | Progress of running and recent runs, background ones included. |
| `/cdx:cleanup` | Removes this session's finished run records; `--archive` also archives the Codex threads. |
| `/cdx:help [command]` | Every command, flag, exit code and available model; with a command name, its details and examples. |

## Flags

Put flags before the prompt text.

| Flag | Meaning |
| :--- | :--- |
| `--model <slug>` | Model, e.g. `gpt-6.3-astra`. See `/cdx:models`. |
| `--effort <level>` | `low` · `medium` · `high` · `xhigh` · `max` · `ultra` · `persistent` (levels vary by model). |
| `--fast` | Fast service tier: quicker, uses more quota. `--service-tier <tier>` for others. |
| `--verbosity <level>` | Reply detail: `low` · `medium` · `high`. |
| `--reasoning-summary <mode>` | `auto` · `concise` · `detailed` · `none`; shown in the `/cdx:status` log. |
| `--thread <id>` | Continue a Codex thread (`codex exec resume`). Every run prints `[codex] thread: <id>`. |
| `--fork <id>` | Branch a copy of a thread and continue the copy (`codex exec fork`). |
| `--plan` | Read-only, plan-only run. Carry it out with `/cdx:delegate --thread <id> proceed`. |
| `--sandbox <mode>` | `read-only` · `workspace-write` · `danger-full-access` (overrides the command's default). |
| `--approve-for-me` | Delegate only: Codex's automatic reviewer decides requests to run commands outside the sandbox (Codex 0.180+). |
| `--search` | Live web search. `--web-search <mode>` picks `disabled`, `cached`, `indexed` or `live`. |
| `--no-subagents` | Keep Codex from starting subagents (new threads, Codex 0.180+). |
| `--image <file>` | Attach images to the prompt (repeatable). |
| `--json-schema '<schema>'` | Structured final reply (Codex `--output-schema`), printed as JSON. Works with `/cdx:review` too. |
| `--add-dir <dir>` | Extra writable directory (new threads). |
| `--cd <dir>` | Run from another directory. |
| `--profile <name>` | Codex config profile (new threads). |
| `--timeout <dur>` | Stop after `90s` / `15m` / `2h`. Defaults: review 15m, image 10m, others none. |
| `--worktree` | Run in a new Codex-managed git worktree; the reply ends with its path, and `--thread` follow-ups stay in it. |
| `--ephemeral` | Don't save the thread. |
| `--oss [--local-provider ollama\|lmstudio]` | Local open-source model. |
| `-c key=value` | Any Codex config override. |

Other `codex exec` flags are passed through unchanged.

## Examples

```text
/cdx:ask --effort high why does tests/test_pager.py flake under -n 4?
/cdx:delegate --background add retries with jitter to src/http/client.py and extend its tests
/cdx:delegate --plan migrate the settings loader to pydantic v3
/cdx:delegate --thread 01a2… proceed
/cdx:review --base main focus on the auth changes
/cdx:research --background current best practice for SQLite WAL on network filesystems
/cdx:image --output assets/logo.png a flat, minimal fox logo, orange on white
/cdx:ask --image /tmp/screenshot.png what is misaligned in this layout?
```

## Output

```text
[codex] thread: 01a2… (started) — progress: ~/.cache/codex-plugin-cc/runs/….log   (stderr, at launch)
<Codex's final reply>                                                            (stdout)
[codex] thread: 01a2… (follow up with --thread 01a2…)                            (stdout)
[codex] summary: 3/3 steps · 6 tool calls (shell×5, edit×1) · edited: a.py · 42s · 61.2k tokens   (stderr)
```

Exit codes: `0` ok · `1` not signed in / nothing to review · `3` Codex error ·
`64` bad usage · `124` timeout (partial reply) · `127` codex not installed.

## How it works

- Every run is a headless `codex exec --json` with `approval_policy="never"`
  (unless `--approve-for-me` is given);
  the sandbox decides what Codex may touch: read-only for ask, research,
  review and image, workspace-write for delegate.
- `scripts/cdx-stream.py` turns Codex's JSONL events into a progress log, a
  status file for `/cdx:status`, and the final reply plus summary. Edited
  files come from a git snapshot taken before and after the run, so edits
  made through shell commands are listed too.
- `--timeout` is enforced by the wrapper (Codex has no built-in one).
- Codex's own threads are kept by Codex; `/cdx:cleanup` only removes the
  plugin's run records unless `--archive` is given.

## What isn't available

Interactive features can't run headlessly from Claude Code: interactive
approvals, `codex agents`, `codex app` and remote control. Run `codex`
yourself in a terminal for those.

## Environment variables

| Variable | Effect |
| :--- | :--- |
| `CDX_TIMEOUT` | Timeout for every command (`0` = none). |
| `CDX_PROGRESS=1` | Stream progress lines to stderr live. |
| `CDX_PLAIN_OUTPUT=1` | Print Codex's own text output, without the stream parser. |
| `CDX_NO_SESSION_GUIDE=1` | Don't inject the usage guide at session start. |
| `CDX_NO_UPDATE_CHECK=1` | Don't check GitHub for a newer plugin version. |

## License

MIT. See [LICENSE](LICENSE).

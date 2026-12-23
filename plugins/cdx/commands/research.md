---
description: Delegate a research investigation to Codex (live web search, read-only, high effort) through the cdx:runner subagent
argument-hint: "[--background] [--model <slug>] [--effort <level>] [--thread <id>] <topic or question>"
allowed-tools: Agent, Bash(bash:*)
---

Hand a research task to the `cdx:runner` subagent
(`subagent_type: "cdx:runner"`).

Raw user request:
$ARGUMENTS

## Models available right now

!`bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" models --brief`

Use only a model from this list, with an effort level listed for it. If the
user asks for one that isn't there, tell them and suggest the closest match.
Without a request for a model or effort, omit both flags. Research then
runs at effort `high`, whatever default the list shows.

## How to forward

Build the prompt for the subagent as:

```
[research] [flags...] <topic text, verbatim>
```

The `[research]` marker tells the runner to use the wrapper's `research`
subcommand, which adds structured research instructions (Background, Key
findings, Caveats, Sources with links), live web search, the read-only
sandbox and `--effort high` (unless the user gave another effort).

- Strip only `--background`. Keep `--model`, `--effort`, `--thread`,
  `--image`, `--json-schema`, `--timeout`, `--fast`, `--verbosity`,
  `--web-search` and `-c` flags right after the
  marker so the runner forwards them.
- For a follow-up on earlier research, pass `--thread <id>`; the wrapper
  then sends the text as-is, without the research preamble.

## Routing rules

- Research is often long-running: launch with `run_in_background: true`
  when the request contains `--background`, and suggest it otherwise for
  broad topics.

## Response style

Return the subagent's output verbatim, keeping the `[codex] thread:` and
`[codex] summary:` lines.

- While a background investigation runs, check on it with `/cdx:status`.
- Once the research is relayed and no follow-up is pending, run
  `/cdx:cleanup`.

If the user did not supply a topic, ask what they want researched.

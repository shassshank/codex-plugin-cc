---
description: Ask the Codex CLI a one-shot question (read-only) and return its answer verbatim
argument-hint: "[--model <slug>] [--effort <level>] [--thread <id>] [--search] [--image <file>] <prompt>"
allowed-tools: Bash(bash:*)
---

Forward the user's question to Codex via the wrapper script. Return Codex's
response verbatim. Do not paraphrase or add commentary.

The user's request:

```
$ARGUMENTS
```

## Models available right now

!`bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" models --brief`

Use only a model from this list, with an effort level listed for it. If the
user asks for one that isn't there, tell them and suggest the closest match.
Without a request for a model or effort, omit both flags.

## How to invoke

Extract leading flags and pass them as arguments; everything else is the
prompt body. Feed the prompt via stdin using a single-quoted heredoc
(`<<'PROMPT_EOF2'`) to prevent shell expansions:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" ask [flags...] <<'PROMPT_EOF2'
<raw prompt text, verbatim>
PROMPT_EOF2
```

Flags worth knowing (all optional):

- `--model <slug>`: one from the list above.
- `--effort <low|medium|high|xhigh|max|ultra>`: reasoning effort.
- `--thread <id>`: continue an earlier Codex thread with its full history.
- `--fork <id>`: branch a copy of a thread and ask the copy.
- `--search`: let Codex search the web live.
- `--fast`: quicker replies on the fast service tier, which uses more quota.
- `--verbosity <low|medium|high>`: how detailed the reply is.
- `--image <file>`: attach a screenshot or image (repeatable).
- `--json-schema '<object schema>'`: structured reply, printed as JSON.
- `--cd <dir>`, `--timeout <dur>`, `-c key=value`.

Notes:

- `/cdx:ask` runs in Codex's **read-only sandbox**: Codex can read files and
  run read-only commands but cannot change anything. If the user wants Codex
  to change files, use `/cdx:delegate`.
- If the wrapper reports `codex is not installed` or `not authenticated`,
  stop and tell the user to run `/cdx:setup`.
- If the request is empty, ask what they want to ask Codex.
- The output ends with `[codex] thread: <id>`. Keep it in the reply: the
  next `/cdx:ask` or `/cdx:delegate` can continue it with `--thread <id>`.
- Exit code `3` is a Codex error (turn failed, model unavailable): relay the
  `[codex] error:` line and suggest retrying or another `--model`.
- For multi-step or long-running work, suggest `/cdx:delegate`, which
  supports `--background`.

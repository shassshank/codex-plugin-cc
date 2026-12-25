---
description: Run Codex's code review on uncommitted changes, a branch (--base) or a commit (--commit)
argument-hint: "[--base <branch> | --commit <sha>] [--model <slug>] [--effort <level>] [focus text]"
allowed-tools: Bash(bash:*)
---

Run a code review through Codex's built-in reviewer (`codex exec review`).
Scope:

- default: uncommitted changes (staged, unstaged and untracked files);
- `--base <branch>`: everything on the current branch since it left
  `<branch>`;
- `--commit <sha>`: the changes one commit introduced (`--title <t>`
  labels it).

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

Extract `--base`, `--commit`, `--title`, `--model`, `--effort`,
`--timeout`, `--fast`, `--search`, `--json-schema` and `-c` flags and pass them as arguments. The remaining text is
focus text. Pass it via stdin using a single-quoted heredoc:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" review [flags...] <<'PROMPT_EOF2'
<focus text, verbatim>
PROMPT_EOF2
```

With no focus text, redirect stdin from `/dev/null` so the wrapper does not
wait on it. Codex then runs its standard review preset for the scope:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" review [--base <branch> | --commit <sha>] </dev/null
```

The review is read-only (Codex's read-only sandbox) and times out after
15 minutes by default (`--timeout` changes it). Codex collects the diff
itself; don't paste it.

With `--json-schema '<object schema>'` the findings come back as JSON. Codex's
built-in reviewer has no structured output, so the wrapper sends a review
prompt for the same scope instead.

Return Codex's response verbatim, including the `[codex] thread:` line. To
have Codex fix what it found, use
`/cdx:delegate --thread <id> fix what you found`.

If the wrapper reports there are no uncommitted changes, relay that and
suggest `--base <branch>` or `--commit <sha>`.

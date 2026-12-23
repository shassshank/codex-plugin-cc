---
description: Generate an image with Codex's built-in image_generation tool, optionally saved into the project
argument-hint: "[--output <path>] [--ref <image>] [--name <slug>] [--model <slug>] <description>"
allowed-tools: Bash(bash:*)
---

Ask Codex to generate an image. The wrapper builds the prompt, finds the
saved file (Codex keeps images in `~/.codex/generated_images/<thread-id>/`),
and optionally copies it into the project.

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

Parse the request:

- `--output <path>`: optional. Copy the result here. Codex saves PNG; if
  the extension differs (e.g. `.jpg`, `.webp`), the wrapper converts it with
  `sips` (macOS) or ImageMagick and warns if neither is available.
- `--ref <image>`: optional, repeatable. A reference image Codex should
  edit or base the new image on.
- `--name <slug>`: optional file-name hint.
- `--model <slug>`, `--effort <level>`, `--timeout <dur>` (default 10m).
- The remaining text is the description.

Feed the description via stdin using a single-quoted heredoc:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" image [--output <path>] [--ref <image>] [--name <slug>] <<'PROMPT_EOF2'
<description text, verbatim>
PROMPT_EOF2
```

## Notes

- Relay the wrapper's output, including the `[wrapper] generated:` path and
  any `[wrapper] converted …` / `copied to:` line.
- Follow-up edits ("make it darker"): pass `--thread <id>` from the
  `[codex] thread:` line with the new instruction.
- If no description was given, ask what to generate.
- If the wrapper reports `codex is not installed` or `not authenticated`,
  tell the user to run `/cdx:setup`.

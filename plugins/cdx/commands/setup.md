---
description: Verify the Codex CLI (`codex`) is installed and signed in; offer to install it if missing
allowed-tools: Bash(bash:*), Bash(npm:*), Bash(brew:*), Bash(codex:*), AskUserQuestion
---

Run:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cdx-run.sh" check
```

Then interpret the JSON output:

- If `installed: false`, use `AskUserQuestion` once to offer installation.
  Options:
  - `Install with npm (Recommended)` — run `npm install -g @openai/codex`,
    then re-run the check.
  - `Install with Homebrew` — run `brew install --cask codex`, then re-run
    the check.
  - `Skip for now` — explain that the `/cdx:*` commands will fail until
    `codex` is installed.

- If `installed: true` but `auth: missing`, tell the user to sign in, either:
  - `! codex login` — ChatGPT account sign-in in the browser, **or**
  - `! printenv OPENAI_API_KEY | codex login --with-api-key` — API key.

- If `auth` is `chatgpt` or `api-key`, report that everything is ready in one
  short status line (include the version).
- If `auth` is `unknown`, the sign-in could not be verified; say the next
  `/cdx:*` call will tell.
- If `warning` is non-empty, relay it (it suggests `codex update`).
- If the user reports Codex problems beyond install/sign-in, run
  `codex doctor --summary` and relay its result.

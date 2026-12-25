#!/usr/bin/env bash
# session-guide.sh is a SessionStart hook. It injects a compact "which /cdx command /
# flag to use when" guide into Claude's context, so delegation to Codex picks
# the right options without the user having to spell them out. Runs on
# startup, resume, /clear and compaction. Never blocks or fails the session.
# Opt out with CDX_NO_SESSION_GUIDE=1.

set -u

[ "${CDX_NO_SESSION_GUIDE:-}" = "1" ] && exit 0

if command -v codex >/dev/null 2>&1 || [ -x "$HOME/.local/bin/codex" ] \
    || [ -x "/opt/homebrew/bin/codex" ] || [ -x "/usr/local/bin/codex" ]; then
  status_line="codex is installed."
else
  status_line="codex is NOT installed. If the user wants Codex, run /cdx:setup first."
fi

read -r -d '' guide <<'GUIDE'
cdx plugin (OpenAI Codex CLI): when to use what. STATUS_LINE

Commands
- /cdx:ask: one-shot question or quick second opinion; read-only sandbox.
- /cdx:delegate: self-contained coding/refactor/debug task Codex carries out (workspace-write sandbox, edits without asking). --background for long work; --plan to get a plan first; --worktree to keep edits off the checkout.
- /cdx:research: investigation with live web search, read-only, effort high; prefer --background.
- /cdx:review: Codex's own read-only code review: uncommitted changes by default, --base <branch> or --commit <sha>; add focus text when the user has a concern.
- /cdx:image: generated images (Codex image_generation); --output <path> to place it in the project, --ref <img> to edit an image.
- /cdx:models: live model catalog with effort levels; check before naming a model you are unsure exists.
- /cdx:usage: remaining account quota and reset times; costs no quota. Check it before large or repeated delegations, or after a limit error.
- /cdx:status: progress of running/recent Codex runs (background ones too); /cdx:status <id> for one run's log.
- /cdx:cleanup: remove this session's finished run records. Run it yourself once the Codex work for the task is relayed and nothing is pending. --stop only to end a run of yours you no longer need.

Flags (before the prompt text)
- --thread <id>: ALWAYS use for follow-ups on earlier Codex work; every reply ends with "[codex] thread: <id>". --fork <id> branches a copy to try another approach.
- --model <slug>: only when the user asks or the task clearly needs it (*-luna fast/cheap, *-sol everyday, *-astra hardest, *-terra visual). Otherwise omit.
- --effort low|medium|high|xhigh|max|ultra: low for lookups/trivial edits, high for debugging, architecture, research and risky reviews; omit for ordinary tasks.
- --fast: quicker, uses more quota; only when the user wants speed. --verbosity low for terse replies. --approve-for-me (delegate): lets Codex's automatic reviewer approve commands outside the sandbox; only on explicit user request.
- --search for current web info; --image <file> to attach screenshots; --json-schema '<object schema>' for machine-readable replies; --add-dir <path> for files outside the repo; --timeout <dur> to bound a run (review 15m, image 10m default).
- --sandbox danger-full-access and --dangerously-bypass-approvals-and-sandbox: only on explicit user request.

Efficiency
- Point Codex at files by path; don't paste file contents or diffs. Ask for compact output.
- Codex cannot see this conversation: include file paths, the goal and what is already ruled out.

Results
- Relay output verbatim, keeping the "[codex] thread:" line. The "[codex] summary:" line lists steps, tool calls and edited files; use it instead of asking Codex what it changed.
- Exit 3 = Codex error (relay "[codex] error:", retry once or another --model). Exit 124 = timed out, partial reply (continue with --thread <id>). Exit 1 "not authenticated" or 127 = tell the user to run /cdx:setup.
GUIDE

guide="${guide/STATUS_LINE/$status_line}"

# Models and effort levels, from Codex's cached catalog (no network wait).
# The /cdx commands load the live list again each time they are used.
models="$("$(cd "$(dirname "$0")" && pwd)/cdx-run.sh" models --brief --cached 2>/dev/null)" || models=""
[ -n "$models" ] && guide="$guide

$models
For the current list later in the session, run /cdx:models."

j_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$(j_esc "$guide")"
exit 0

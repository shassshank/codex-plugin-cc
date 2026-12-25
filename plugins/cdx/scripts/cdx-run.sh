#!/usr/bin/env bash
# cdx-run.sh — Claude Code wrapper around the OpenAI Codex CLI (`codex`).
# Subcommands: check | ask | delegate | research | review | image | models |
#              usage | status | cleanup | help.
# Every run goes through `codex exec --json` (or `exec resume` / `exec fork`
# / `exec review`), headless: approvals are off and the sandbox mode decides
# what Codex may touch.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Oldest Codex release the plugin is tested on (exec resume/fork/review
# with --json, -o, --output-schema, image generation, `debug models`).
MIN_CODEX_VERSION="0.175.0"
# First release with --effort, --web-search, --service-tier, --verbosity,
# --reasoning-summary and --approvals-reviewer on `codex exec`. It also warns
# when the same settings are given with -c, which older releases need.
NATIVE_FLAGS_VERSION="0.180.0"

find_codex() {
  if command -v codex >/dev/null 2>&1; then
    command -v codex
    return 0
  fi
  local candidate
  for candidate in \
      "$HOME/.local/bin/codex" \
      "/opt/homebrew/bin/codex" \
      "/usr/local/bin/codex" \
      "$HOME/.npm-global/bin/codex"; do
    if [ -x "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

# auth_status [codex-path]: api-key | chatgpt | missing | unknown.
# `codex login status` answers offline from ~/.codex/auth.json (or the
# keychain); OPENAI_API_KEY / CODEX_API_KEY in the environment also work.
auth_status() {
  local path out rc=0
  path="${1:-$(find_codex | head -n1)}" || { echo "unknown"; return; }
  out="$("$path" login status 2>&1 </dev/null)" || rc=$?
  if printf '%s' "$out" | grep -qi 'logged in using chatgpt'; then
    echo "chatgpt"
  elif printf '%s' "$out" | grep -qi 'logged in using an api key\|api key'; then
    if [ "$rc" -eq 0 ]; then echo "api-key"; else echo "missing"; fi
  elif [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qi 'logged in'; then
    echo "chatgpt"
  elif [ -n "${OPENAI_API_KEY:-}" ] || [ -n "${CODEX_API_KEY:-}" ]; then
    echo "api-key"
  elif printf '%s' "$out" | grep -qi 'not logged in'; then
    echo "missing"
  else
    echo "unknown"
  fi
}

j_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# version_lt A B: succeeds when x.y.z version A is older than B.
version_lt() {
  local va="${1%%[!0-9.]*}" vb="${2%%[!0-9.]*}"
  [ -n "$va" ] && [ -n "$vb" ] || return 1  # unparseable: don't warn
  local IFS=.
  local -a a=($va) b=($vb)
  local i
  for i in 0 1 2; do
    local x="${a[$i]:-0}" y="${b[$i]:-0}"
    case "$x$y" in ''|*[!0-9]*) return 1 ;; esac
    [ "$((10#$x))" -lt "$((10#$y))" ] && return 0
    [ "$((10#$x))" -gt "$((10#$y))" ] && return 1
  done
  return 1
}

cmd_check() {
  local path
  if ! path="$(find_codex | head -n1)"; then
    cat <<JSON
{ "installed": false, "path": "", "version": "", "auth": "unknown", "warning": "",
  "error": "codex binary not found; install with: npm install -g @openai/codex  (or: brew install --cask codex)" }
JSON
    return 0
  fi
  local version auth warning=""
  version="$("$path" --version 2>/dev/null | head -n1 || echo unknown)"
  version="${version#codex-cli }"
  auth="$(auth_status "$path")"
  if version_lt "$version" "$MIN_CODEX_VERSION"; then
    warning="codex $version is older than $MIN_CODEX_VERSION, which this plugin is tested on; some flags (exec fork, review presets, --output-schema) may be missing. Update with: codex update"
  elif version_lt "$version" "$NATIVE_FLAGS_VERSION"; then
    warning="codex $version works, but --approve-for-me needs $NATIVE_FLAGS_VERSION or newer. Update with: codex update"
  fi
  printf '{ "installed": true, "path": "%s", "version": "%s", "auth": "%s", "warning": "%s", "error": "" }\n' \
    "$(j_esc "$path")" "$(j_esc "$version")" "$(j_esc "$auth")" "$(j_esc "$warning")"
}

require_ready() {
  local path
  if ! path="$(find_codex | head -n1)"; then
    echo "error: codex is not installed." >&2
    echo "       install: npm install -g @openai/codex   (or: brew install --cask codex)" >&2
    exit 127
  fi
  if [ "$(auth_status "$path")" = "missing" ]; then
    echo "error: codex is not authenticated." >&2
    echo "       run \`codex login\` once (ChatGPT sign-in), or: printenv OPENAI_API_KEY | codex login --with-api-key" >&2
    exit 1
  fi
  echo "$path"
}

runs_dir() {
  local d="${XDG_CACHE_HOME:-$HOME/.cache}/codex-plugin-cc/runs"
  mkdir -p "$d" 2>/dev/null && chmod 700 "$d" 2>/dev/null
  printf '%s' "$d"
}

# duration_secs <dur>: 90 / 90s / 15m / 2h / 0 -> seconds (empty on bad input).
duration_secs() {
  local d="$1"
  case "$d" in
    ''|0) echo 0 ;;
    *[!0-9smh]*) echo "" ;;
    *h) echo $(( ${d%h} * 3600 )) ;;
    *m) echo $(( ${d%m} * 60 )) ;;
    *s) echo "${d%s}" ;;
    *)  echo "$d" ;;
  esac
}

# ------------------------------------------------------------ option parsing
#
# add_config <key=value>: a -c override. Settings the wrapper has an option
# for go through that option, so an explicit value beats the command's default
# (research: effort high, live search) and Codex gets its dedicated flag.
add_config() {
  local key="${1%%=*}" val="${1#*=}"
  val="${val#[\"\']}"; val="${val%[\"\']}"
  case "$key" in
    model_reasoning_effort)  O_EFFORT="$val" ;;
    web_search)              O_WEB_SEARCH="$val" ;;
    service_tier)            O_TIER="$val" ;;
    model_verbosity)         O_VERBOSITY="$val" ;;
    model_reasoning_summary) O_SUMMARY="$val" ;;
    *)                       O_PASS+=(-c "$1") ;;
  esac
}

# parse_opts <args...>: wrapper + Codex options shared by ask / delegate /
# research / review / image. Sets the O_* globals and REST (the arguments
# left after the options: the prompt text, if passed positionally).
parse_opts() {
  O_MODEL=""; O_EFFORT=""; O_THREAD=""; O_FORK=""; O_SANDBOX=""; O_WEB_SEARCH=""
  O_TIER=""; O_VERBOSITY=""; O_SUMMARY=""; O_APPROVE=0
  O_SCHEMA=""; O_PROFILE=""; O_CD=""; O_TIMEOUT=""; O_PLAN=0
  O_BASE=""; O_COMMIT=""; O_UNCOMMITTED=0; O_TITLE=""
  O_NAME=""; O_OUTPUT=""
  O_IMAGES=(); O_REFS=(); O_ADD_DIRS=(); O_PASS=()
  REST=()
  local need
  while [ $# -gt 0 ]; do
    need=""
    case "$1" in
      --model|-m)       need=model ;;
      --model=*)        O_MODEL="${1#*=}" ;;
      --effort)         need=effort ;;
      --effort=*)       O_EFFORT="${1#*=}" ;;
      --thread|--conversation|--resume) need=thread ;;
      --thread=*|--conversation=*|--resume=*) O_THREAD="${1#*=}" ;;
      --fork)           need=fork ;;
      --fork=*)         O_FORK="${1#*=}" ;;
      --sandbox|-s)     need=sandbox ;;
      --sandbox=*)      O_SANDBOX="${1#*=}" ;;
      --read-only)      O_SANDBOX="read-only" ;;
      --search)         O_WEB_SEARCH="live" ;;
      --web-search)     need=web_search ;;
      --web-search=*)   O_WEB_SEARCH="${1#*=}" ;;
      --fast)           O_TIER="fast" ;;
      --service-tier)   need=tier ;;
      --service-tier=*) O_TIER="${1#*=}" ;;
      --verbosity)      need=verbosity ;;
      --verbosity=*)    O_VERBOSITY="${1#*=}" ;;
      --reasoning-summary)   need=summary ;;
      --reasoning-summary=*) O_SUMMARY="${1#*=}" ;;
      --approve-for-me) O_APPROVE=1 ;;
      --image|-i)       need=image ;;
      --image=*)        O_IMAGES+=("${1#*=}") ;;
      --ref)            need=ref ;;
      --ref=*)          O_REFS+=("${1#*=}") ;;
      --json-schema|--output-schema) need=schema ;;
      --json-schema=*|--output-schema=*) O_SCHEMA="${1#*=}" ;;
      --add-dir)        need=add_dir ;;
      --add-dir=*)      O_ADD_DIRS+=("${1#*=}") ;;
      --cd|-C)          need=cd ;;
      --cd=*)           O_CD="${1#*=}" ;;
      --profile|-p)     need=profile ;;
      --profile=*)      O_PROFILE="${1#*=}" ;;
      --timeout|--print-timeout) need=timeout ;;
      --timeout=*|--print-timeout=*) O_TIMEOUT="${1#*=}" ;;
      --plan)           O_PLAN=1 ;;
      --mode)           # `--mode plan` alias for --plan
        if [ "${2:-}" = "plan" ]; then O_PLAN=1; shift; else need=passmode; fi ;;
      --base)           need=base ;;
      --base=*)         O_BASE="${1#*=}" ;;
      --commit)         need=commit ;;
      --commit=*)       O_COMMIT="${1#*=}" ;;
      --uncommitted)    O_UNCOMMITTED=1 ;;
      --title)          need=title ;;
      --title=*)        O_TITLE="${1#*=}" ;;
      --name)           need=name ;;
      --name=*)         O_NAME="${1#*=}" ;;
      --output|-o)      need=output ;;
      --output=*)       O_OUTPUT="${1#*=}" ;;
      -c|--config)      need=config ;;
      --config=*)       add_config "${1#*=}" ;;
      --env|--local-provider|--remote|--remote-auth-token-env|--enable|--disable|--thread-source|--approvals-reviewer|--cyber-access-program|--color)
                        need=passval ;;
      --)               shift; REST=("$@"); break ;;
      -*)               O_PASS+=("$1") ;;   # other Codex flags, passed through
      *)                REST=("$@"); break ;;
    esac
    if [ -n "$need" ]; then
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "error: $1 requires a value" >&2
        exit 64
      fi
      case "$need" in
        model)    O_MODEL="$2" ;;
        effort)   O_EFFORT="$2" ;;
        thread)   O_THREAD="$2" ;;
        fork)     O_FORK="$2" ;;
        sandbox)  O_SANDBOX="$2" ;;
        image)    O_IMAGES+=("$2") ;;
        ref)      O_REFS+=("$2") ;;
        schema)   O_SCHEMA="$2" ;;
        add_dir)  O_ADD_DIRS+=("$2") ;;
        cd)       O_CD="$2" ;;
        profile)  O_PROFILE="$2" ;;
        timeout)  O_TIMEOUT="$2" ;;
        base)     O_BASE="$2" ;;
        commit)   O_COMMIT="$2" ;;
        title)    O_TITLE="$2" ;;
        name)     O_NAME="$2" ;;
        output)   O_OUTPUT="$2" ;;
        config)   add_config "$2" ;;
        web_search) O_WEB_SEARCH="$2" ;;
        tier)     O_TIER="$2" ;;
        verbosity) O_VERBOSITY="$2" ;;
        summary)  O_SUMMARY="$2" ;;
        passval|passmode) O_PASS+=("$1" "$2") ;;
      esac
      shift 2
    else
      shift
    fi
  done
  if [ -n "$O_SANDBOX" ]; then
    case "$O_SANDBOX" in
      read-only|workspace-write|danger-full-access) ;;
      *) echo "error: --sandbox must be read-only, workspace-write or danger-full-access" >&2; exit 64 ;;
    esac
  fi
  if [ -n "$O_EFFORT" ]; then
    case "$O_EFFORT" in
      none|minimal|low|medium|high|xhigh|max|ultra|persistent) ;;
      *) echo "error: --effort must be low, medium, high, xhigh, max, ultra or persistent (see /cdx:models for each model's levels)" >&2; exit 64 ;;
    esac
  fi
  case "$O_WEB_SEARCH" in
    ''|disabled|cached|indexed|live) ;;
    *) echo "error: --web-search must be disabled, cached, indexed or live" >&2; exit 64 ;;
  esac
  case "$O_VERBOSITY" in
    ''|low|medium|high) ;;
    *) echo "error: --verbosity must be low, medium or high" >&2; exit 64 ;;
  esac
  case "$O_SUMMARY" in
    ''|auto|concise|detailed|none) ;;
    *) echo "error: --reasoning-summary must be auto, concise, detailed or none" >&2; exit 64 ;;
  esac
  if [ -n "$O_THREAD" ] && [ -n "$O_FORK" ]; then
    echo "error: use either --thread <id> (continue) or --fork <id> (branch), not both" >&2
    exit 64
  fi
  if [ -n "$O_TIMEOUT" ] && [ -z "$(duration_secs "$O_TIMEOUT")" ]; then
    echo "error: --timeout takes a duration like 90s, 15m or 2h (0 = no limit)" >&2
    exit 64
  fi
}

# read_prompt: the prompt from REST, or stdin when it is not a terminal.
read_prompt() {
  PROMPT=""
  if [ "${#REST[@]}" -gt 0 ]; then
    PROMPT="${REST[*]}"
  elif [ ! -t 0 ]; then
    PROMPT="$(cat)"
    PROMPT="${PROMPT%$'\n'}"
  fi
}

# ------------------------------------------------------------ running codex
#
# add_setting <flag> <config-key> <value>: one Codex setting, as its own flag
# where this Codex version and subcommand have it, else as a -c override.
add_setting() {
  local flag="$1" key="$2" val="$3" native="$NATIVE_FLAGS"
  [ -n "$val" ] || return 0
  case "${CODEX_ARGS[1]:-}:$flag" in
    review:--web-search|resume:--service-tier) native=0 ;;
  esac
  if [ "$native" -eq 1 ]; then
    CODEX_ARGS+=("$flag" "$val")
  else
    CODEX_ARGS+=(-c "$key=\"$val\"")
  fi
}

# build_codex_args <kind> <codex-path>: fill CODEX_ARGS from the O_* globals.
#   kind: exec (new thread, or resume/fork when O_THREAD/O_FORK is set) or
#   review (`exec review`; REVIEW_PRESET set by the caller).
# Sets JSON_REPLY=1 and SCHEMA_FILE when an output schema is used.
build_codex_args() {
  local kind="$1" sandbox="${O_SANDBOX:-$DEFAULT_SANDBOX}" approval="never" version
  version="$("$2" --version 2>/dev/null </dev/null | head -n1 || true)"
  version="${version#codex-cli }"
  NATIVE_FLAGS=1
  if version_lt "$version" "$NATIVE_FLAGS_VERSION"; then NATIVE_FLAGS=0; fi
  if [ "$O_APPROVE" -eq 1 ]; then
    if [ "$kind" = "review" ] || [ "$sandbox" != "workspace-write" ]; then
      echo "error: --approve-for-me needs the workspace-write sandbox; use it with /cdx:delegate (without --plan)" >&2
      exit 64
    fi
    if [ "$NATIVE_FLAGS" -eq 0 ]; then
      echo "error: --approve-for-me needs codex $NATIVE_FLAGS_VERSION or newer (found $version). Update with: codex update" >&2
      exit 64
    fi
    approval="on-request"
  fi
  CODEX_ARGS=(exec)
  local fresh=1
  if [ "$kind" = "review" ]; then
    CODEX_ARGS+=(review)
    fresh=0
  elif [ -n "$O_THREAD" ]; then
    CODEX_ARGS+=(resume); fresh=0
  elif [ -n "$O_FORK" ]; then
    CODEX_ARGS+=(fork); fresh=0
  fi
  CODEX_ARGS+=(--json --skip-git-repo-check
               -c "approval_policy=\"$approval\""
               -c "sandbox_mode=\"$sandbox\"")
  [ -n "$O_MODEL" ]  && CODEX_ARGS+=(-m "$O_MODEL")
  [ "$O_APPROVE" -eq 1 ] && CODEX_ARGS+=(--approvals-reviewer auto-review)
  add_setting --effort            model_reasoning_effort  "$O_EFFORT"
  add_setting --web-search        web_search              "$O_WEB_SEARCH"
  add_setting --service-tier      service_tier            "$O_TIER"
  add_setting --verbosity         model_verbosity         "$O_VERBOSITY"
  add_setting --reasoning-summary model_reasoning_summary "$O_SUMMARY"
  if [ "$kind" != "review" ]; then
    local img
    for img in "${O_IMAGES[@]+"${O_IMAGES[@]}"}" "${O_REFS[@]+"${O_REFS[@]}"}"; do
      [ -f "$img" ] || { echo "error: image not found: $img" >&2; exit 64; }
      CODEX_ARGS+=(-i "$img")
    done
  fi
  if [ -n "$O_SCHEMA" ]; then
    if [ -f "$O_SCHEMA" ]; then
      SCHEMA_FILE="$O_SCHEMA"
    else
      SCHEMA_FILE="$RUN_TMP/schema.json"
      printf '%s\n' "$O_SCHEMA" > "$SCHEMA_FILE"
    fi
    CODEX_ARGS+=(--output-schema "$SCHEMA_FILE")
    JSON_REPLY=1
  fi
  local d
  for d in "${O_ADD_DIRS[@]+"${O_ADD_DIRS[@]}"}"; do
    if [ "$fresh" -eq 1 ]; then
      CODEX_ARGS+=(--add-dir "$d")
    else
      echo "[wrapper] --add-dir is only supported on a new thread; ignoring $d" >&2
    fi
  done
  if [ -n "$O_PROFILE" ]; then
    if [ "$fresh" -eq 1 ]; then
      CODEX_ARGS+=(-p "$O_PROFILE")
    else
      echo "[wrapper] --profile is only supported on a new thread; ignoring it" >&2
    fi
  fi
  CODEX_ARGS+=(-o "$RUN_TMP/last-message.txt")
  CODEX_ARGS+=("${O_PASS[@]+"${O_PASS[@]}"}")
}

# run_codex <codex-path> <label> <prompt-file|"">: run `codex "${CODEX_ARGS[@]}"`
# (plus the thread id and `-` for a stdin prompt), stream its events through
# cdx-stream.py, enforce the timeout, and return the exit code
# (0 ok, 3 codex error, 124 timeout).
run_codex() {
  local path="$1" label="$2" prompt_file="$3"
  local -a args=("${CODEX_ARGS[@]}")
  [ -n "$O_THREAD" ] && [ "${CODEX_ARGS[1]}" = "resume" ] && args+=("$O_THREAD")
  [ -n "$O_FORK" ] && [ "${CODEX_ARGS[1]}" = "fork" ] && args+=("$O_FORK")
  local stdin_src="/dev/null"
  if [ -n "$prompt_file" ]; then
    args+=(-)
    stdin_src="$prompt_file"
  fi

  local timeout="${CDX_TIMEOUT:-${O_TIMEOUT:-${DEFAULT_TIMEOUT:-}}}"
  local secs
  secs="$(duration_secs "$timeout")"; secs="${secs:-0}"

  if [ "${CDX_PLAIN_OUTPUT:-}" = "1" ] || ! command -v python3 >/dev/null 2>&1; then
    # No stream parsing: drop --json and print codex's own output.
    local -a plain=()
    local a
    for a in "${args[@]}"; do [ "$a" = "--json" ] || plain+=("$a"); done
    "$path" "${plain[@]}" <"$stdin_src"
    return
  fi

  label="${label%%$'\n'*}"; label="${label:0:120}"
  local dir run_id log_file status_file
  dir="$(runs_dir)"
  run_id="$(date +%Y%m%d-%H%M%S)-$$"
  log_file="$dir/$run_id.log"
  status_file="$dir/$run_id.json"
  [ -d "$dir" ] || { log_file=""; status_file=""; }
  # Keep two days of run history.
  find "$dir" -maxdepth 1 \( -name '*.log' -o -name '*.json' \) -mtime +2 -delete 2>/dev/null || true

  # Snapshot the working tree so files Codex changes (through apply_patch
  # or plain shell commands) can be listed in the summary.
  local snap=""
  if [ "${O_SANDBOX:-$DEFAULT_SANDBOX}" != "read-only" ]; then
    snap="$RUN_TMP/snapshot.json"
    python3 "$SCRIPT_DIR/cdx-stream.py" --snapshot > "$snap" 2>/dev/null || snap=""
  fi

  local fifo="$RUN_TMP/events" err_file="$RUN_TMP/stderr" tflag="$RUN_TMP/timed-out"
  mkfifo "$fifo"
  "$path" "${args[@]}" <"$stdin_src" >"$fifo" 2>"$err_file" &
  local cpid=$!
  local wpid=""
  if [ "$secs" -gt 0 ]; then
    (
      trap 'exit 0' TERM
      sleep "$secs" &
      wait $!
      if kill -0 "$cpid" 2>/dev/null; then
        : > "$tflag"
        kill -TERM "$cpid" 2>/dev/null
        sleep 5
        kill -KILL "$cpid" 2>/dev/null
      fi
    ) </dev/null >/dev/null 2>&1 &
    wpid=$!
  fi

  local prc=0 rc=0
  local continued=0
  [ -n "$O_THREAD$O_FORK" ] && continued=1
  CDX_CONTINUED="$continued" CDX_RUN_LABEL="$label" CDX_CLAUDE_SESSION="${CLAUDE_CODE_SESSION_ID:-}" \
  CDX_WRAPPER_PID="$$" CDX_LAST_MESSAGE="$RUN_TMP/last-message.txt" \
  CDX_SNAPSHOT="$snap" CDX_TIMEOUT_FLAG="$tflag" CDX_JSON_REPLY="${JSON_REPLY:-0}" \
    python3 "$SCRIPT_DIR/cdx-stream.py" "$log_file" "$status_file" <"$fifo" || prc=$?
  wait "$cpid" || rc=$?
  if [ -n "$wpid" ]; then
    pkill -TERM -P "$wpid" 2>/dev/null || true
    kill -TERM "$wpid" 2>/dev/null || true
  fi

  # Codex's stderr is mostly chatter; keep real problems.
  grep -vE '^(Reading additional input from stdin|Reading prompt from stdin)' "$err_file" >&2 || true

  if [ -e "$tflag" ]; then
    echo "[wrapper] codex hit the ${timeout} timeout and was stopped; the reply above is partial or empty." >&2
    echo "[wrapper] continue it with --thread <id>, or retry with a longer --timeout (0 = no limit)." >&2
    return 124
  fi
  if [ "$prc" -ne 0 ]; then return "$prc"; fi
  if [ "$rc" -ne 0 ]; then
    echo "[codex] exited with status $rc" >&2
    return 3
  fi
  return 0
}

new_run_tmp() {
  RUN_TMP="$(mktemp -d "${TMPDIR:-/tmp}/cdx_run.XXXXXX")"
  trap 'rm -rf "${RUN_TMP:-}"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

maybe_cd() {
  if [ -n "$O_CD" ]; then
    cd "$O_CD" || { echo "error: cannot cd to $O_CD" >&2; exit 64; }
  fi
}

PLAN_PREAMBLE='PLAN ONLY. Do not modify any files and do not run commands that change state. Investigate as needed, then reply with a concise, numbered implementation plan: the files to change, what each change is, risks, and how to verify. The plan will be reviewed before anything is implemented.

Task:
'

# run_task <mode> <args...>: shared body of ask / delegate / research.
run_task() {
  local mode="$1"; shift
  parse_opts "$@"
  read_prompt
  if [ -z "$PROMPT" ]; then
    echo "error: $mode requires a prompt (argument or stdin)" >&2
    exit 64
  fi
  case "$mode" in
    ask)      DEFAULT_SANDBOX="read-only" ;;
    delegate) DEFAULT_SANDBOX="workspace-write" ;;
    research)
      DEFAULT_SANDBOX="read-only"
      [ -n "$O_WEB_SEARCH" ] || O_WEB_SEARCH="live"
      [ -n "$O_EFFORT" ] || O_EFFORT="high"
      if [ -z "$O_THREAD" ]; then
        PROMPT="Conduct a thorough research investigation on the following topic. Use web search to find authoritative, current sources (and read the local code when the topic concerns it). Summarize the current state of knowledge, surface disagreements or open questions, and structure the answer with clear sections: Background, Key findings, Caveats, Sources (with links).

Topic: $PROMPT"
      fi ;;
  esac
  if [ "$O_PLAN" -eq 1 ]; then
    O_SANDBOX="read-only"
    PROMPT="$PLAN_PREAMBLE$PROMPT"
  fi
  local path
  path="$(require_ready)"
  maybe_cd
  new_run_tmp
  printf '%s\n' "$PROMPT" > "$RUN_TMP/prompt.txt"
  build_codex_args exec "$path"
  run_codex "$path" "$PROMPT" "$RUN_TMP/prompt.txt"
}

cmd_ask()      { run_task ask "$@"; }
cmd_delegate() { run_task delegate "$@"; }
cmd_research() { run_task research "$@"; }

# review [--base REF | --commit SHA | --uncommitted] [--title T] [focus]
# Without focus text: Codex's built-in review preset for that scope.
# With --json-schema: a plain read-only `codex exec` with a review prompt,
# because `exec review` does not support --output-schema.
# With focus text: a custom review prompt naming the same scope (Codex
# does not accept focus text together with a preset).
cmd_review() {
  parse_opts "$@"
  read_prompt
  local focus="$PROMPT"
  DEFAULT_SANDBOX="read-only"
  DEFAULT_TIMEOUT="15m"
  if [ -n "$O_THREAD" ] || [ -n "$O_FORK" ]; then
    echo "error: review always starts a fresh thread; to discuss or fix a review, use /cdx:delegate --thread <id>" >&2
    exit 64
  fi
  local scopes=0
  [ -n "$O_BASE" ] && scopes=$((scopes + 1))
  [ -n "$O_COMMIT" ] && scopes=$((scopes + 1))
  [ "$O_UNCOMMITTED" -eq 1 ] && scopes=$((scopes + 1))
  if [ "$scopes" -gt 1 ]; then
    echo "error: pick one of --base, --commit or --uncommitted" >&2
    exit 64
  fi
  local path
  path="$(require_ready)"
  maybe_cd
  local repo
  if ! repo="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    echo "error: $(pwd) is not inside a git repository." >&2
    exit 1
  fi
  cd "$repo"
  if [ -n "$O_BASE" ]; then
    git rev-parse --verify --quiet "$O_BASE^{commit}" >/dev/null \
      || { echo "error: unknown base ref '$O_BASE'." >&2; exit 1; }
  elif [ -n "$O_COMMIT" ]; then
    git rev-parse --verify --quiet "$O_COMMIT^{commit}" >/dev/null \
      || { echo "error: unknown commit '$O_COMMIT'." >&2; exit 1; }
  elif [ -z "$(git status --porcelain 2>/dev/null)" ]; then
    echo "error: no uncommitted changes in $repo. Make changes first, or use --base <branch> / --commit <sha>." >&2
    exit 1
  fi

  new_run_tmp
  local label prompt_file="" kind="review"
  [ -n "$O_SCHEMA" ] && kind="exec"
  build_codex_args "$kind" "$path"
  if [ -z "$focus" ] && [ "$kind" = "review" ]; then
    if [ -n "$O_BASE" ]; then
      CODEX_ARGS+=(--base "$O_BASE"); label="review vs $O_BASE"
    elif [ -n "$O_COMMIT" ]; then
      CODEX_ARGS+=(--commit "$O_COMMIT"); label="review of $O_COMMIT"
    else
      CODEX_ARGS+=(--uncommitted); label="review of uncommitted changes"
    fi
    [ -n "$O_TITLE" ] && CODEX_ARGS+=(--title "$O_TITLE")
  else
    local scope
    if [ -n "$O_BASE" ]; then
      scope="the changes on the current branch against the base branch '$O_BASE' (the diff from \`git merge-base $O_BASE HEAD\` to the working tree, including uncommitted changes to tracked files; leave untracked files out)"
    elif [ -n "$O_COMMIT" ]; then
      scope="the changes introduced by commit $O_COMMIT (\`git show $O_COMMIT\`)"
    else
      scope="the uncommitted changes in this repository: staged, unstaged and untracked files (\`git status\`, \`git diff HEAD\`)"
    fi
    printf 'Review %s. Report concrete, prioritized findings (correctness, edge cases, security, maintainability) with file and line references. Do not modify files.\n' "$scope" > "$RUN_TMP/prompt.txt"
    [ -n "$focus" ] && printf '\nFocus: %s\n' "$focus" >> "$RUN_TMP/prompt.txt"
    prompt_file="$RUN_TMP/prompt.txt"
    label="review: ${focus:-structured findings}"
  fi
  run_codex "$path" "$label" "$prompt_file"
}

lower_ext() {
  local base="${1##*/}"
  local ext="${base##*.}"
  [ "$ext" = "$base" ] && ext=""
  printf '%s' "$ext" | tr '[:upper:]' '[:lower:]'
}

# copy_image <src> <dest>: copy, converting format when the extensions
# disagree (Codex saves PNG; asking for out.jpg should give a JPEG).
copy_image() {
  local src="$1" dest="$2"
  local src_ext dest_ext
  src_ext="$(lower_ext "$src")"
  dest_ext="$(lower_ext "$dest")"
  [ "$src_ext" = "jpg" ] && src_ext="jpeg"
  [ "$dest_ext" = "jpg" ] && dest_ext="jpeg"
  mkdir -p "$(dirname "$dest")" 2>/dev/null || true

  if [ -z "$dest_ext" ] || [ "$src_ext" = "$dest_ext" ]; then
    cp "$src" "$dest"
    echo "[wrapper] copied to: $dest"
    return 0
  fi
  if command -v sips >/dev/null 2>&1 \
      && sips -s format "$dest_ext" "$src" --out "$dest" >/dev/null 2>&1; then
    echo "[wrapper] converted $src_ext -> $dest_ext: $dest"
    return 0
  fi
  if command -v magick >/dev/null 2>&1 && magick "$src" "$dest" >/dev/null 2>&1; then
    echo "[wrapper] converted $src_ext -> $dest_ext: $dest"
    return 0
  fi
  cp "$src" "$dest"
  echo "[wrapper] copied to: $dest"
  echo "[wrapper] warning: source is .$src_ext but $dest was requested and no converter (sips/magick) was available; the file contents are still $src_ext." >&2
}

# image [--name S] [--output P] [--ref IMG]... [--model M] <description>
# Uses Codex's built-in image_generation tool. Codex stores results under
# $CODEX_HOME/generated_images/<thread-id>/.
cmd_image() {
  parse_opts "$@"
  read_prompt
  local description="$PROMPT"
  if [ -z "$description" ]; then
    echo "error: image requires a description" >&2
    exit 64
  fi
  DEFAULT_SANDBOX="read-only"
  DEFAULT_TIMEOUT="10m"
  local path
  path="$(require_ready)"
  maybe_cd
  new_run_tmp

  local name_clause="" ref_clause=""
  [ -n "$O_NAME" ] && name_clause=" If you can choose the file name, use \"${O_NAME}\"."
  [ "${#O_REFS[@]}" -gt 0 ] && ref_clause=" Use the attached image(s) as the reference to edit or base the new image on."
  printf '%s\n' "Use your built-in image generation tool to create the following image.${ref_clause} Description: ${description}.${name_clause}

After the tool returns, end your reply with a single line in this exact format (no quotes, no markdown, nothing after it):
IMAGE_PATH: <absolute filesystem path to the saved image>" > "$RUN_TMP/prompt.txt"

  build_codex_args exec "$path"
  local response rc=0
  response="$(run_codex "$path" "image: $description" "$RUN_TMP/prompt.txt")" || rc=$?
  printf '%s\n' "$response"

  local src tid
  src="$(printf '%s' "$response" \
    | sed -n 's/^[[:space:]]*IMAGE_PATH:[[:space:]]*//p' | tail -n1 | tr -d '`"' )"
  if [ -z "$src" ] || [ ! -f "$src" ]; then
    src="$(printf '%s' "$response" \
      | grep -oE '/[^[:space:]`"]+\.(png|jpg|jpeg|webp|gif)' | tail -n1 || true)"
  fi
  if [ -z "$src" ] || [ ! -f "$src" ]; then
    # Fall back to Codex's own image store for this thread.
    tid="$(printf '%s' "$response" | sed -n 's/^\[codex\] thread: \([^ ]*\).*/\1/p' | tail -n1)"
    if [ -n "$tid" ]; then
      src="$(ls -t "${CODEX_HOME:-$HOME/.codex}/generated_images/$tid/"* 2>/dev/null | head -n1 || true)"
    fi
  fi

  if [ -n "$src" ] && [ -f "$src" ]; then
    echo
    echo "[wrapper] generated: $src"
    if [ -n "$O_OUTPUT" ]; then
      copy_image "$src" "$O_OUTPUT"
    fi
  else
    echo
    echo "[wrapper] warning: no generated image was found (no IMAGE_PATH line, and nothing in Codex's generated_images folder for this thread)." >&2
    [ -n "$O_OUTPUT" ] && echo "[wrapper]          the copy to $O_OUTPUT was skipped." >&2
    [ "$rc" -eq 0 ] && rc=3
  fi
  return "$rc"
}

# models_brief [--cached]: compact model + effort list. The command files and
# the usage-guide skill load it into Claude's context, so it must never fail:
# without a catalog it says so and succeeds. --cached reads Codex's cached
# catalog first, so session start never waits for the network.
models_brief() {
  local path raw="" home="${CODEX_HOME:-$HOME/.codex}" out=""
  if [ "${1:-}" = "--cached" ] && [ -f "$home/models_cache.json" ]; then
    raw="$(cat "$home/models_cache.json" 2>/dev/null)" || raw=""
  fi
  if [ -z "$raw" ] && path="$(find_codex | head -n1)"; then
    raw="$("$path" debug models 2>/dev/null </dev/null)" || raw=""
  fi
  if [ -z "$raw" ] && [ -f "$home/models_cache.json" ]; then
    raw="$(cat "$home/models_cache.json" 2>/dev/null)" || raw=""
  fi
  if [ -n "$raw" ] && command -v python3 >/dev/null 2>&1; then
    out="$(printf '%s' "$raw" | python3 "$SCRIPT_DIR/cdx-models.py" 0 "$home/config.toml" brief 2>/dev/null)" || out=""
  fi
  if [ -n "$out" ]; then
    printf '%s\n' "$out"
  else
    echo "Codex's model list is not available right now; omit --model and --effort, or run /cdx:models."
  fi
}

# models [--all]: the live model catalog (`codex debug models`), falling
# back to Codex's cached catalog.
cmd_models() {
  local all=0
  case "${1:-}" in
    --all) all=1 ;;
    --brief) models_brief "${2:-}"; return 0 ;;
  esac
  local path
  path="$(require_ready)"
  local raw=""
  raw="$("$path" debug models 2>/dev/null </dev/null)" || raw=""
  if [ -z "$raw" ] && [ -f "${CODEX_HOME:-$HOME/.codex}/models_cache.json" ]; then
    raw="$(cat "${CODEX_HOME:-$HOME/.codex}/models_cache.json")"
  fi
  if [ -z "$raw" ]; then
    echo "error: could not read Codex's model list (codex debug models failed)." >&2
    exit 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    printf '%s\n' "$raw"
    return 0
  fi
  printf '%s' "$raw" | python3 "$SCRIPT_DIR/cdx-models.py" "$all" "${CODEX_HOME:-$HOME/.codex}/config.toml"
}

# usage: remaining account quota and reset times, from `codex app-server`.
cmd_usage() {
  local path
  path="$(require_ready)"
  if [ "$(auth_status "$path")" = "api-key" ]; then
    echo "Codex is signed in with an API key: usage is billed per token, without 5-hour or weekly limits."
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "error: usage needs python3." >&2
    exit 1
  fi
  python3 "$SCRIPT_DIR/cdx-usage.py" "$path"
}

# status [--all] [<thread-id|run-id>]: show codex runs started through this
# wrapper (newest first) from the per-run status files cdx-stream.py writes.
# Without --all, finished runs older than an hour are left out. With an id,
# print that run's progress log.
cmd_status() {
  local all=0 want=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      -*) echo "error: unknown status flag '$1'" >&2; exit 64 ;;
      *) want="$1" ;;
    esac
    shift
  done
  if ! command -v python3 >/dev/null 2>&1; then
    echo "error: status needs python3." >&2
    exit 1
  fi
  python3 - "$(runs_dir)" "$all" "$want" <<'PY'
import glob, json, os, sys, time
d, show_all, want = sys.argv[1], sys.argv[2] == "1", sys.argv[3]
now = time.time()

def alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError, TypeError):
        return False

def ago(t):
    s = max(0, int(now - t))
    if s < 90: return "%ds" % s
    if s < 5400: return "%dm" % (s // 60)
    return "%dh%02dm" % (s // 3600, s % 3600 // 60)

runs = []
for path in glob.glob(os.path.join(d, "*.json")):
    try:
        with open(path, encoding="utf-8") as f:
            st = json.load(f)
    except (OSError, ValueError):
        continue
    st["run_id"] = os.path.basename(path)[:-5]
    st["log"] = path[:-5] + ".log"
    if st.get("status") == "running" and not alive(st.get("pid")):
        st["status"] = "ended without a result (killed?)"
    runs.append(st)
runs.sort(key=lambda r: r.get("started", 0), reverse=True)

if want:
    match = [r for r in runs if want in (r.get("thread_id"), r["run_id"])]
    if not match:
        print("no codex run with id %s in %s" % (want, d)); sys.exit(1)
    r = match[0]
    print("run %s · %s · thread %s" % (r["run_id"], r.get("status"), r.get("thread_id") or "?"))
    try:
        with open(r["log"], encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        lines = []
    tail = lines[-40:]
    if len(lines) > len(tail):
        print("… %d earlier lines in %s" % (len(lines) - len(tail), r["log"]))
    print("\n".join(tail))
    sys.exit(0)

if not show_all:
    runs = [r for r in runs if r.get("status") == "running" or now - r.get("updated", 0) < 3600]
if not runs:
    print("no codex runs recorded" if show_all else "no codex runs in the last hour (use --all for older ones)")
    sys.exit(0)
for r in runs:
    steps = r.get("steps") or []
    done = sum(1 for s in steps if s.get("status") == "done")
    current = next((s.get("title") for s in steps if s.get("status") != "done"), "")
    head = "%-9s %s · started %s ago · updated %s ago" % (
        r.get("status", "?"), r.get("thread_id") or "(no thread yet)",
        ago(r.get("started", now)), ago(r.get("updated", now)))
    print(head)
    if r.get("worktree"): print("  worktree: %s" % r["worktree"])
    if r.get("label"): print("  task:  %s" % r["label"][:100])
    bits = []
    if steps: bits.append("steps %d/%d%s" % (done, len(steps), (" — next: " + current[:70]) if current else ""))
    if r.get("tools"): bits.append("%d tool call%s" % (r["tools"], "" if r["tools"] == 1 else "s"))
    if r.get("edited"): bits.append("edited: " + ", ".join(r["edited"][:5]))
    if bits: print("  " + " · ".join(bits))
    if r.get("last"): print("  last:  %s" % r["last"][:140])
    print("  run:   %s  (/cdx:status %s shows its log)" % (r["run_id"], r["run_id"]))
PY
}

# cleanup [--stop] [--all] [--archive] [<thread-id|run-id>...]: delete run
# records (progress log + status file) once Claude is done with them.
# Default scope: finished runs started by this Claude session. --all widens
# it to every session's finished runs. --stop also ends this session's
# still-running codex runs. --archive also archives the removed runs'
# Codex threads (`codex archive <id>`; they can be unarchived later, and
# --thread <id> no longer lists them in Codex's picker).
cmd_cleanup() {
  local stop=0 all=0 archive=0 ids=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --stop) stop=1 ;;
      --all) all=1 ;;
      --archive) archive=1 ;;
      -*) echo "error: unknown cleanup flag '$1'" >&2; exit 64 ;;
      *) ids+=("$1") ;;
    esac
    shift
  done
  if ! command -v python3 >/dev/null 2>&1; then
    echo "error: cleanup needs python3." >&2
    exit 1
  fi
  local codex_path=""
  codex_path="$(find_codex | head -n1 || true)"
  python3 - "$(runs_dir)" "$stop" "$all" "${CLAUDE_CODE_SESSION_ID:-}" "$archive" "$codex_path" "${ids[@]+"${ids[@]}"}" <<'PY'
import glob, json, os, signal, subprocess, sys, time
d, stop, all_sessions, session = sys.argv[1], sys.argv[2] == "1", sys.argv[3] == "1", sys.argv[4]
archive, codex = sys.argv[5] == "1", sys.argv[6]
ids = set(sys.argv[7:])

def alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError, TypeError):
        return False

def stop_run(st):
    """SIGTERM the codex process under the run's wrapper."""
    wpid = st.get("wrapper_pid")
    if not wpid or not alive(wpid):
        return False
    try:
        kids = subprocess.run(["pgrep", "-P", str(wpid)], capture_output=True, text=True).stdout.split()
    except OSError:
        kids = []
    hit = False
    for k in kids:
        try:
            cmd = subprocess.run(["ps", "-o", "command=", "-p", k], capture_output=True, text=True).stdout
        except OSError:
            cmd = ""
        if "codex" in cmd and "cdx-stream.py" not in cmd:
            try:
                os.kill(int(k), signal.SIGTERM)
                hit = True
            except OSError:
                pass
    return hit

removed, stopped, archived, kept_running, skipped_other = [], [], [], 0, 0
for path in sorted(glob.glob(os.path.join(d, "*.json"))):
    try:
        with open(path, encoding="utf-8") as f:
            st = json.load(f)
    except (OSError, ValueError):
        st = {}
    run_id = os.path.basename(path)[:-5]
    running = st.get("status") == "running" and alive(st.get("pid"))
    named = bool(ids) and (run_id in ids or st.get("thread_id") in ids)
    mine = bool(session) and st.get("claude_session") == session
    if ids and not named:
        continue
    if not ids and not (mine or all_sessions):
        skipped_other += 1
        continue
    if running:
        if not (stop and (mine or named)):
            kept_running += 1
            continue
        if stop_run(st):
            stopped.append(st.get("thread_id") or run_id)
            # Let cdx-stream.py see EOF and write its last status first,
            # or it would recreate the record after we delete it.
            for _ in range(50):
                if not alive(st.get("pid")):
                    break
                time.sleep(0.1)
    for p in (path, path[:-5] + ".log"):
        try:
            os.remove(p)
        except OSError:
            pass
    removed.append(run_id)
    tid = st.get("thread_id")
    if archive and tid and codex and tid not in archived:
        try:
            r = subprocess.run([codex, "archive", tid], capture_output=True, text=True,
                               stdin=subprocess.DEVNULL, timeout=30)
            if r.returncode == 0:
                archived.append(tid)
        except (OSError, subprocess.TimeoutExpired):
            pass

for log in glob.glob(os.path.join(d, "*.log")):
    if not os.path.exists(log[:-4] + ".json") and (all_sessions or log[:-4].rsplit("/", 1)[-1] in ids):
        try:
            os.remove(log)
        except OSError:
            pass

msg = "removed %d codex run record%s" % (len(removed), "" if len(removed) == 1 else "s")
if stopped:
    msg += "; stopped %d running codex run%s (%s)" % (len(stopped), "" if len(stopped) == 1 else "s", ", ".join(stopped))
if archived:
    msg += "; archived %d codex thread%s" % (len(archived), "" if len(archived) == 1 else "s")
print(msg + ".")
if kept_running:
    print("kept %d running run%s (pass --stop to end %s)." % (
        kept_running, "" if kept_running == 1 else "s", "it" if kept_running == 1 else "them"))
if skipped_other and not removed:
    print("%d record%s from other or earlier Claude sessions left alone (use --all)." % (
        skipped_other, "" if skipped_other == 1 else "s"))
if not archived:
    print("Codex's own threads are unchanged; --thread <id> still works.")
PY
}

# help_topic <command>: what one command does, when to use it, its options
# and examples. Fails for an unknown command.
help_topic() {
  case "$1" in
    setup) cat <<'HELP'
/cdx:setup
  Checks that the Codex CLI is installed, recent enough and signed in, and
  offers to install it if it is missing.
  Use it: once after installing the plugin, or when a command reports
  "not installed" or "not authenticated".
  Options: none
HELP
      ;;
    ask) cat <<'HELP'
/cdx:ask [flags] <question>
  Asks Codex one question and returns its answer. Codex can read the project
  but cannot change it (read-only sandbox).
  Use it for: explanations, second opinions, debugging ideas.
  Not for: changing files (use /cdx:delegate).
  Useful flags: --model, --effort, --thread, --fork, --search, --image,
  --json-schema, --fast, --verbosity, --timeout
  Examples
    /cdx:ask --effort high why does tests/test_pager.py flake under -n 4?
    /cdx:ask --image /tmp/screen.png what is misaligned here?
    /cdx:ask --thread <id> and how would you fix it?
HELP
      ;;
    delegate) cat <<'HELP'
/cdx:delegate [--background] [flags] <task>
  Hands a task to Codex, which edits files in the project and runs commands
  without asking (workspace-write sandbox, network off by default).
  Use it for: self-contained fixes, refactors, features and debugging.
  Options
    --background       keep working here; follow it with /cdx:status
    --plan             get a plan first, change nothing
    --worktree         work in a new git worktree, not your checkout
    --thread <id>      continue earlier Codex work, reviews included
    --fork <id>        try another approach on a copy of the thread
    --add-dir <dir>    another directory Codex may write to
    --approve-for-me   Codex's automatic reviewer may approve commands
                       outside the sandbox (codex 0.180+)
  Also: --model, --effort, --search, --image, --json-schema, --timeout, --fast
  Examples
    /cdx:delegate --background add retries to src/http/client.py and test them
    /cdx:delegate --plan migrate the settings loader to pydantic v3
    /cdx:delegate --thread <id> proceed
HELP
      ;;
    research) cat <<'HELP'
/cdx:research [--background] [flags] <topic>
  Investigates a topic with live web search and answers with Background, Key
  findings, Caveats and Sources. Read-only; effort high unless you set one.
  Use it for: questions that need current sources. It can take minutes, so
  --background is a good default.
  Useful flags: --model, --effort, --thread, --web-search, --timeout, --fast
  Examples
    /cdx:research --background SQLite WAL on network filesystems
    /cdx:research --thread <id> compare that with DuckDB
HELP
      ;;
    review) cat <<'HELP'
/cdx:review [--base <branch> | --commit <sha>] [flags] [focus text]
  Runs Codex's own code review. Read-only; stops after 15m by default.
  Scope
    (default)          uncommitted changes, untracked files included
    --base <branch>    everything since the current branch left <branch>
    --commit <sha>     one commit (--title <t> labels it)
  Focus text narrows what it looks for. A review always starts a new thread.
  Useful flags: --model, --effort, --timeout, --fast, --json-schema
  Examples
    /cdx:review
    /cdx:review --base main focus on the auth changes
    /cdx:delegate --thread <id> fix what you found
HELP
      ;;
    image) cat <<'HELP'
/cdx:image [--output <path>] [--ref <image>] [--name <slug>] <description>
  Generates an image. Stops after 10m by default.
  Options
    --output <path>    copy the result here, converting to the extension
    --ref <image>      image to edit or base the new one on (repeatable)
    --name <slug>      file name hint
    --thread <id>      change an earlier image ("make it darker")
  Also: --model, --effort, --timeout
  Examples
    /cdx:image --output assets/logo.png a flat, minimal fox logo on white
    /cdx:image --ref assets/logo.png --output assets/dark.png on dark blue
HELP
      ;;
    models) cat <<'HELP'
/cdx:models [--all]
  Lists the models your account can use right now: name, effort levels
  (* = default), description and any retirement date.
  Use it: before choosing --model or --effort.
  Options: --all also lists hidden and legacy models
HELP
      ;;
    usage) cat <<'HELP'
/cdx:usage
  Shows what is left of your Codex quota (5-hour and weekly limits) and when
  it resets. Calls no model, so it costs no quota.
  Use it: before large or repeated delegations, or after a limit error.
  Options: none
HELP
      ;;
    status) cat <<'HELP'
/cdx:status [--all] [<id>]
  Shows running Codex runs and those from the last hour: state, to-do steps,
  tool calls, edited files and latest activity.
  Use it: to follow a --background run.
  Options
    <id>     thread or run id: show that run's log (last 40 lines)
    --all    include older runs (kept for two days)
HELP
      ;;
    cleanup) cat <<'HELP'
/cdx:cleanup [--stop] [--all] [--archive] [<id>...]
  Deletes the records and logs of this session's finished runs. Codex keeps
  its threads, so --thread <id> still works.
  Options
    <id>...      only these runs
    --stop       also end this session's running Codex runs
    --all        also finished runs from other Claude sessions
    --archive    also archive the threads (undo: codex unarchive <id>)
HELP
      ;;
    help) cat <<'HELP'
/cdx:help [<command>]
  Without a name: every command, flag, exit code and the available models.
  With a name: details and examples for that command, e.g. /cdx:help review
HELP
      ;;
    *) return 1 ;;
  esac
}

cmd_help() {
  local topic="${1:-}"
  topic="${topic#/}"; topic="${topic#cdx:}"
  if [ -n "$topic" ]; then
    if ! help_topic "$topic"; then
      echo "error: no command '$topic'. Commands: setup ask delegate research review image models usage status cleanup help" >&2
      exit 64
    fi
    case "$topic" in
      ask|delegate|research|review|image) echo; models_brief ;;
    esac
    return 0
  fi
  cat <<'HELP'
/cdx:* commands (Claude Code plugin for the OpenAI Codex CLI)

Slash commands
  /cdx:setup                    Verify codex install + sign-in; offers install if missing.
  /cdx:ask [flags] <prompt>     One-shot question. Read-only sandbox.
  /cdx:delegate [--background] [flags] <task>
                                Hand a task to the cdx:runner subagent. Codex edits
                                files in the workspace (workspace-write sandbox).
  /cdx:research [--background] [flags] <topic>
                                Research with live web search, read-only, effort high.
  /cdx:review [--base REF | --commit SHA] [focus]
                                Codex's own code review: uncommitted changes (incl.
                                untracked files) by default. Read-only. 15m timeout.
  /cdx:image [--output P] [--ref IMG] [--name S] <description>
                                Generate an image with Codex's image_generation tool.
  /cdx:models [--all]           Live model catalog with descriptions + effort levels.
  /cdx:usage                    Remaining quota and reset times. Costs no quota.
  /cdx:status [--all] [ID]      Progress of codex runs (background ones too).
  /cdx:cleanup [--stop] [--all] [--archive] [ID...]
                                Remove this session's finished run records;
                                --archive also archives their Codex threads.
  /cdx:help [command]           This help, or details and examples for one
                                command (e.g. /cdx:help delegate).

Which one to use
  A question, nothing changed      /cdx:ask why is this query slow?
  Work done in the project         /cdx:delegate fix the failing pager test
  A plan before any edits          /cdx:delegate --plan split up utils.py
  Bugs in your changes             /cdx:review   (or --base main)
  Current facts with sources       /cdx:research --background <topic>
  A picture                        /cdx:image --output logo.png a fox logo
  Continue earlier Codex work      /cdx:delegate --thread <id> now add tests

Flags (before the prompt text)
  --model, -m <slug>            Model, from the model list below.
  --effort <level>              low | medium | high | xhigh | max | ultra |
                                persistent (levels vary by model; persistent can
                                run very long, so pair it with --timeout).
  --fast                        Fast service tier: quicker, uses more quota.
  --service-tier <tier>         Any other service tier, e.g. flex.
  --verbosity <level>           low | medium | high: how detailed the reply is.
  --reasoning-summary <mode>    auto | concise | detailed | none; summaries show
                                up in the /cdx:status log.
  --thread <id>                 Continue a Codex thread (codex exec resume <id>).
                                Every run ends with "[codex] thread: <id>".
  --fork <id>                   Branch a copy of a thread and continue the copy
                                (codex exec fork) — try another approach safely.
  --sandbox <mode>              read-only | workspace-write | danger-full-access.
                                Defaults: ask/research/review/image read-only,
                                delegate workspace-write.
  --plan                        Read-only, plan-only run; carry it out with
                                /cdx:delegate --thread <id> proceed.
  --approve-for-me              Delegate only: Codex may ask to run a command
                                outside the sandbox; its automatic reviewer
                                decides (codex 0.180+). Only on explicit request.
  --search                      Live web search (on by default for research).
  --web-search <mode>           disabled | cached | indexed | live.
  --no-subagents                Keep Codex from starting subagents (new threads,
                                codex 0.180+).
  --image, -i <file>            Attach image(s) to the prompt (repeatable).
  --json-schema '<schema>'|file Structured final reply (--output-schema);
                                the wrapper pretty-prints the JSON.
  --add-dir <dir>               Extra writable directory (new threads only).
  --cd, -C <dir>                Run from another directory.
  --profile, -p <name>          Use a Codex config profile (new threads only).
  --timeout <dur>               Stop the run after 90s / 15m / 2h (0 = none).
                                Defaults: review 15m, image 10m, others none.
                                CDX_TIMEOUT overrides for every command.
  --worktree                    Run in a new Codex-managed git worktree.
  --ephemeral                   Don't persist the thread to disk.
  --oss [--local-provider ollama|lmstudio]
                                Use a local open-source model.
  -c key=value                  Any Codex config override.
  Other Codex exec flags are passed through unchanged
  (--dangerously-bypass-approvals-and-sandbox only on explicit request).

Review scopes
  (default) uncommitted · --base <branch> · --commit <sha> [--title T]

Output
  stderr at launch:  [codex] thread: <id> (started) — progress: <log>
  stdout:            the final reply, then  [codex] thread: <id> (follow up with --thread <id>)
                     [codex] worktree: <path>, for runs in a --worktree
  stderr at end:     [codex] summary: 4/4 steps · 6 tool calls (shell×5, edit×1) · edited: a.py · 42s · 61.2k tokens
  CDX_PROGRESS=1 streams progress lines live; CDX_PLAIN_OUTPUT=1 prints
  codex's own text output instead.

Exit codes
  0 ok · 1 not signed in / no changes to review · 3 codex error or turn
  failed (see [codex] error:) · 64 bad wrapper usage · 124 timeout (partial
  reply; follow up with --thread) · 127 codex not installed.

Not available headlessly (use the codex TUI yourself): interactive
approvals, `codex agents`, `codex app`, remote-control.

HELP
  models_brief
}

main() {
  case "${1:-}" in
    check)              cmd_check ;;
    ask)      shift;    cmd_ask "$@" ;;
    delegate) shift;    cmd_delegate "$@" ;;
    research) shift;    cmd_research "$@" ;;
    review)   shift;    cmd_review "$@" ;;
    image)    shift;    cmd_image "$@" ;;
    models)   shift;    cmd_models "$@" ;;
    usage)              cmd_usage ;;
    status)   shift;    cmd_status "$@" ;;
    cleanup)  shift;    cmd_cleanup "$@" ;;
    help|-h|--help)     cmd_help "${2:-}" ;;
    "")                 cmd_help ;;
    *)                  echo "error: unknown subcommand '$1'" >&2; cmd_help >&2; exit 64 ;;
  esac
}

# Skip dispatch when sourced (lets unit tests call functions directly).
if [ "${BASH_SOURCE[0]:-}" = "${0:-}" ]; then
  main "$@"
fi

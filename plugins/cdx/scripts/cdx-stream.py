#!/usr/bin/env python3
"""Process `codex exec --json` output for cdx-run.sh.

Reads Codex's JSONL events on stdin and:

- prints `[codex] thread: <id> (started)` on stderr as soon as the
  `thread.started` event arrives, so a run that is killed or times out can
  still be resumed with `--thread <id>`;
- writes a readable progress log (commands, file changes, web searches,
  MCP tool calls, Codex's to-do list and interim messages) plus a small
  JSON status file, which `cdx-run.sh status` (`/cdx:status`) reads;
- mirrors the progress lines to stderr live when CDX_PROGRESS=1;
- at the end prints the final reply (pretty-printed JSON when an output
  schema was used), the `[codex] thread:` line, and a one-line
  `[codex] summary:` on stderr, and exits 0 (done), 3 (turn failed / no
  result) or 124 (the wrapper's timeout fired).

Usage:
  cdx-stream.py <log-file> <status-file>   (either may be "" to skip)
  cdx-stream.py --snapshot                 (print a JSON snapshot of the
                                            git working tree's dirty files)

Environment (set by cdx-run.sh):
  CDX_RUN_LABEL        first line of the task, for /cdx:status
  CDX_CLAUDE_SESSION   Claude Code session id that started the run
  CDX_WRAPPER_PID      pid of cdx-run.sh (cleanup --stop ends its codex child)
  CDX_LAST_MESSAGE     file codex wrote with -o (authoritative final reply)
  CDX_SNAPSHOT         file with a --snapshot taken before the run; files
                       that changed since are reported as edited
  CDX_TIMEOUT_FLAG     file the wrapper's watchdog creates when it fires
  CDX_CONTINUED=1      the run resumed or forked a thread (Codex then reports
                       token usage for the whole thread)
  CDX_JSON_REPLY=1     the run used --output-schema; pretty-print the reply
"""
import glob
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from urllib.parse import unquote, urlsplit

TERMINAL = ("completed", "failed", "declined")


# ---------------------------------------------------------------- snapshot

def git_dirty_files(root):
    """{path: sha1-of-contents or "<deleted>"} for dirty + untracked files."""
    try:
        out = subprocess.run(
            ["git", "-C", root, "status", "--porcelain=v1", "-z", "--untracked-files=all"],
            capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    files = {}
    entries = out.split(b"\0")
    i = 0
    while i < len(entries):
        e = entries[i]
        i += 1
        if len(e) < 4:
            continue
        code, path = e[:2], e[3:].decode("utf-8", "replace")
        if code[:1] in (b"R", b"C"):
            i += 1  # skip the rename source
        full = os.path.join(root, path)
        try:
            with open(full, "rb") as f:
                files[path] = hashlib.sha1(f.read()).hexdigest()
        except OSError:
            files[path] = "<deleted>"
    return files


def git_root():
    try:
        return subprocess.run(["git", "rev-parse", "--show-toplevel"],
                              capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def snapshot():
    root = git_root()
    files = git_dirty_files(root) if root else None
    json.dump({"root": root, "files": files}, sys.stdout)
    return 0


# ---------------------------------------------------------------- stream

LOG_PATH, STATUS_PATH = "", ""
LIVE = os.environ.get("CDX_PROGRESS") == "1"
LABEL = os.environ.get("CDX_RUN_LABEL", "")

state = {
    "pid": os.getpid(),
    "label": LABEL,
    "claude_session": os.environ.get("CDX_CLAUDE_SESSION", ""),
    "wrapper_pid": int(os.environ.get("CDX_WRAPPER_PID") or 0) or None,
    "cwd": os.getcwd(),
    "thread_id": "",
    "started": time.time(),
    "updated": time.time(),
    "status": "running",
    "steps": [],          # Codex's to-do list (todo_list items)
    "tools": 0,
    "tool_errors": 0,
    "edited": [],
    "last": "",
}
tool_counts = {}
messages = []             # agent_message texts, in order
final_answers = []        # those Codex marked as the final answer
warnings_seen = set()
mcp_progress = {}         # item id -> last progress message logged
usage = {}
turn_error = ""          # from turn.failed: always fatal
stream_error = ""        # top-level error events: fatal only without turn.completed
log_fh = None


worktree = {"path": "", "before": {}}


def codex_home():
    return os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")


def find_worktree(tid):
    """Path of the Codex-managed worktree the thread runs in, or "".

    `--json` events don't carry it; Codex's session file does.
    """
    pattern = os.path.join(glob.escape(codex_home()), "sessions", "*", "*", "*",
                           "rollout-*%s.jsonl" % glob.escape(tid))
    base = os.path.realpath(os.path.join(codex_home(), "worktrees")) + os.sep
    for path in glob.glob(pattern):
        try:
            with open(path, encoding="utf-8") as f:
                cwd = json.loads(f.readline())["payload"]["cwd"]
        except (OSError, ValueError, KeyError, TypeError):
            continue
        if isinstance(cwd, str) and os.path.realpath(cwd).startswith(base):
            return cwd
    return ""


def use_worktree(tid, starting):
    """Report paths relative to the thread's worktree, if it has one."""
    if worktree["path"] or not tid:
        return
    path = find_worktree(tid)
    if not path:
        return
    worktree["path"] = state["cwd"] = state["worktree"] = path
    if starting:  # a new worktree is clean; a resumed one may not be
        worktree["before"] = git_dirty_files(path) or {}
    progress("worktree: %s" % path)


def open_log():
    global log_fh
    if not LOG_PATH:
        return
    try:
        old = os.umask(0o077)
        log_fh = open(LOG_PATH, "a", encoding="utf-8")
        os.umask(old)
    except OSError:
        log_fh = None


def write_status():
    if not STATUS_PATH:
        return
    state["updated"] = time.time()
    tmp = STATUS_PATH + ".tmp"
    try:
        old = os.umask(0o077)
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(state, f)
        os.umask(old)
        os.replace(tmp, STATUS_PATH)
    except OSError:
        pass


def progress(line):
    stamp = time.strftime("%H:%M:%S")
    state["last"] = line
    if log_fh:
        try:
            log_fh.write("%s %s\n" % (stamp, line))
            log_fh.flush()
        except OSError:
            pass
    if LIVE:
        sys.stderr.write("[codex] %s\n" % line)
        sys.stderr.flush()


SHELL_WRAP = re.compile(r"^/bin/(?:ba|z)?sh -l?c (['\"])(.*)\1$", re.S)


def short(value, limit=90):
    value = " ".join(str(value).split())
    return value if len(value) <= limit else value[: limit - 1] + "…"


def clean_cmd(cmd):
    m = SHELL_WRAP.match(cmd or "")
    return m.group(2) if m else (cmd or "")


def rel(path):
    try:
        r = os.path.relpath(path, state["cwd"])
        return path if r.startswith("../..") else r
    except ValueError:
        return path


def count(name):
    state["tools"] += 1
    tool_counts[name] = tool_counts.get(name, 0) + 1


def add_edited(path):
    p = rel(path)
    if p and p not in state["edited"]:
        state["edited"].append(p)


def on_todo(item):
    items = item.get("items")
    if not isinstance(items, list):
        return
    old = {(s["title"], s["status"]) for s in state["steps"]}
    clean = []
    for it in items:
        if not isinstance(it, dict):
            continue
        done = it.get("completed")
        clean.append({"title": str(it.get("text", "")),
                      "status": "done" if done else "pending"})
    state["steps"] = clean
    total = len(clean)
    for i, s in enumerate(clean, 1):
        if s["status"] == "done" and (s["title"], "done") not in old:
            progress("step %d/%d done: %s" % (i, total, short(s["title"])))


def on_item(kind, item):
    """kind: item.started / item.updated / item.completed."""
    t = item.get("type")
    done = kind == "item.completed"
    if t == "agent_message":
        if done and item.get("text"):
            messages.append(item["text"])
            if item.get("phase") == "final_answer":
                final_answers.append(item["text"])
            progress("codex: " + short(item["text"], 160))
    elif t == "reasoning":
        if done and item.get("text"):
            progress("thinking: " + short(item["text"], 120))
    elif t == "command_execution":
        cmd = short(clean_cmd(item.get("command")), 100)
        if kind == "item.started":
            progress("→ $ " + cmd)
        elif done:
            count("shell")
            code = item.get("exit_code")
            if item.get("status") in ("failed", "declined") or (isinstance(code, int) and code != 0):
                state["tool_errors"] += 1
                progress("✗ $ %s (exit %s%s)" % (cmd, code, ", " + item["status"]
                                                  if item.get("status") == "declined" else ""))
    elif t == "file_change":
        if done:
            count("edit")
            for ch in item.get("changes") or []:
                if isinstance(ch, dict) and ch.get("path"):
                    add_edited(ch["path"])
                    line = "✎ %s %s" % (ch.get("kind", "update"), rel(ch["path"]))
                    moved = ch.get("move_path_uri")  # codex 0.181+
                    if isinstance(moved, str) and moved.startswith("file://"):
                        moved = unquote(urlsplit(moved).path)
                        add_edited(moved)
                        line += " → " + rel(moved)
                    progress(line)
            if item.get("status") == "failed":
                state["tool_errors"] += 1
    elif t == "mcp_tool_call":
        name = "%s.%s" % (item.get("server", "mcp"), item.get("tool", "?"))
        if kind == "item.started":
            progress("→ mcp %s" % name)
        elif kind == "item.updated":
            note = item.get("progress")
            if note and mcp_progress.get(item.get("id")) != note:
                mcp_progress[item.get("id")] = note
                progress("… mcp %s: %s" % (name, short(note, 140)))
        elif done:
            count("mcp")
            if item.get("status") == "failed" or item.get("error"):
                state["tool_errors"] += 1
                err = item.get("error")
                msg = err.get("message") if isinstance(err, dict) else err
                progress("✗ mcp %s: %s" % (name, short(msg or "failed", 140)))
    elif t == "web_search":
        if done:
            count("web_search")
            q = item.get("query") or (item.get("action") or {}).get("query") or ""
            progress("⌕ web search: %s" % short(q, 100))
    elif t == "tool_call":
        # Tools without an item type of their own. `exec` only wraps other
        # calls, which arrive as their own items, so it is not counted.
        name = item.get("tool") or "tool"
        if done and name != "exec":
            count(name)
            progress("· %s" % name)
    elif t == "collab_tool_call":
        name = item.get("tool") or "subagent"
        if done:
            count(name)
            agents = item.get("agents_states")
            agents = agents.values() if isinstance(agents, dict) else []
            if item.get("status") in ("failed", "interrupted") or any(
                    isinstance(a, dict) and a.get("status") == "errored" for a in agents):
                state["tool_errors"] += 1
                progress("✗ subagent: %s" % name)
            else:
                progress("· subagent: %s" % name)
    elif t == "sub_agent_activity":
        if done:
            progress("· subagent %s" % (item.get("kind") or "activity"))
    elif t in ("hook_prompt", "function_call_output"):
        if done:  # context handed to Codex, not a tool call
            progress("· %s" % t.replace("_", " "))
    elif t == "todo_list":
        on_todo(item)
    elif t == "error":
        msg = item.get("message") or ""
        if msg and msg not in warnings_seen:
            warnings_seen.add(msg)
            progress("warning: " + short(msg, 200))
            sys.stderr.write("[codex] warning: %s\n" % " ".join(msg.split()))
    elif done and t:
        count(t)
        progress("· %s" % t)


def fmt_tokens(n):
    if not isinstance(n, (int, float)) or n <= 0:
        return ""
    return "%.1fk tokens" % (n / 1000.0) if n >= 1000 else "%d tokens" % n


def summary_line():
    parts = []
    if state["steps"]:
        done = sum(1 for s in state["steps"] if s["status"] == "done")
        parts.append("%d/%d steps" % (done, len(state["steps"])))
    if state["tools"]:
        top = sorted(tool_counts.items(), key=lambda kv: -kv[1])[:4]
        parts.append("%d tool call%s (%s)" % (
            state["tools"], "" if state["tools"] == 1 else "s",
            ", ".join("%s×%d" % kv for kv in top)))
    if state["tool_errors"]:
        parts.append("%d failed" % state["tool_errors"])
    if state["edited"]:
        shown = state["edited"][:6]
        more = len(state["edited"]) - len(shown)
        parts.append("edited: " + ", ".join(shown) + (" +%d more" % more if more > 0 else ""))
    parts.append("%.0fs" % (time.time() - state["started"]))
    tok = (usage.get("input_tokens") or 0) + (usage.get("output_tokens") or 0)
    if tok:
        total = " (thread total)" if os.environ.get("CDX_CONTINUED") == "1" else ""
        parts.append(fmt_tokens(tok) + total)
    return " · ".join(parts)


# Untracked files that running code or the OS creates as a side effect; they
# would otherwise show up as "edited" in repos without a .gitignore for them.
NOISE = re.compile(r"(^|/)(__pycache__/|\.DS_Store$|\.pytest_cache/)|\.py[co]$")


def detect_edits():
    snap_file = os.environ.get("CDX_SNAPSHOT", "")
    if not snap_file:
        return
    try:
        with open(snap_file, encoding="utf-8") as f:
            before = json.load(f)
    except (OSError, ValueError):
        return
    root, old = before.get("root"), before.get("files")
    if worktree["path"]:
        root, old = worktree["path"], worktree["before"]
    if not root or old is None:
        return
    new = git_dirty_files(root) or {}
    for path in sorted(set(old) | set(new)):
        if NOISE.search(path):
            continue  # byproducts of running code (bytecode, OS files), not edits
        if old.get(path) != new.get(path):
            add_edited(os.path.join(root, path))


def final_reply():
    reply = ""
    last_file = os.environ.get("CDX_LAST_MESSAGE", "")
    if last_file:
        try:
            with open(last_file, encoding="utf-8") as f:
                reply = f.read()
        except OSError:
            reply = ""
    if not reply.strip() and messages:
        reply = (final_answers or messages)[-1]
    if os.environ.get("CDX_JSON_REPLY") == "1" and reply.strip():
        try:
            reply = json.dumps(json.loads(reply), indent=2)
        except ValueError:
            pass
    return reply


def finish(completed):
    use_worktree(state["thread_id"], False)
    detect_edits()
    timed_out = bool(os.environ.get("CDX_TIMEOUT_FLAG")) and os.path.exists(os.environ["CDX_TIMEOUT_FLAG"])
    reply = final_reply()
    if not completed and not reply and len(messages) > 0:
        reply = "\n\n".join(messages)
    out = sys.stdout
    out.write(reply if reply.endswith("\n") or not reply else reply + "\n")
    tid = state["thread_id"]
    if tid:
        out.write("\n[codex] thread: %s (follow up with --thread %s)\n" % (tid, tid))
    if worktree["path"]:
        out.write("[codex] worktree: %s (edits are there, not in your checkout)\n" % worktree["path"])
    out.flush()
    sys.stderr.write("[codex] summary: %s\n" % summary_line())
    if timed_out:
        state["status"] = "timeout"
        return 124
    if turn_error:
        state["status"] = "error"
        sys.stderr.write("[codex] error: %s\n" % turn_error)
        return 3
    if not completed:
        state["status"] = "ended without a result"
        if stream_error:
            sys.stderr.write("[codex] error: %s\n" % stream_error)
        return 3
    state["status"] = "done"
    return 0


def main():
    global LOG_PATH, STATUS_PATH, turn_error, stream_error
    if sys.argv[1:2] == ["--snapshot"]:
        return snapshot()
    LOG_PATH, STATUS_PATH = (sys.argv[1:3] + ["", ""])[:2]
    open_log()
    if LABEL:
        progress("task: " + short(LABEL, 160))
    write_status()
    completed = False
    last_write = 0.0
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            ev = json.loads(line)
        except ValueError:
            ev = None
        if not isinstance(ev, dict) or "type" not in ev:
            # Not a JSON event (plain text from codex): pass it through.
            sys.stdout.write(raw)
            continue
        kind = ev["type"]
        if kind == "thread.started":
            tid = ev.get("thread_id") or ""
            state["thread_id"] = tid
            if tid:
                note = " — progress: %s" % LOG_PATH if LOG_PATH else ""
                sys.stderr.write("[codex] thread: %s (started)%s\n" % (tid, note))
                sys.stderr.flush()
                progress("started thread %s" % tid)
                use_worktree(tid, True)
            write_status()
        elif kind == "turn.started":
            progress("turn started")
        elif kind.startswith("item."):
            item = ev.get("item")
            if isinstance(item, dict):
                on_item(kind, item)
        elif kind == "turn.completed":
            completed = True
            u = ev.get("usage")
            if isinstance(u, dict):
                for k, v in u.items():
                    if isinstance(v, (int, float)):
                        usage[k] = usage.get(k, 0) + v
            progress("turn completed")
        elif kind == "turn.failed":
            err = ev.get("error")
            turn_error = (err.get("message") if isinstance(err, dict) else str(err or "")) or "turn failed"
            progress("turn failed: " + short(turn_error, 200))
        elif kind == "error":
            msg = ev.get("message") or ""
            if msg:
                stream_error = msg
                progress("error: " + short(msg, 200))
        now = time.time()
        if now - last_write >= 2:
            write_status()
            last_write = now

    rc = finish(completed)
    progress("finished: %s" % state["status"])
    write_status()
    return rc


if __name__ == "__main__":
    try:
        sys.exit(main())
    except BrokenPipeError:
        sys.exit(141)

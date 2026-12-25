#!/usr/bin/env python3
"""Show the signed-in account's Codex quota for /cdx:usage.

Asks a short-lived `codex app-server` (JSON-RPC over stdio) for
`account/rateLimits/read`. No model is called, so it costs no quota.

Usage: cdx-usage.py <codex-path>
Exit codes: 0 ok, 3 Codex error or no answer within 20 seconds.
"""
import json
import subprocess
import sys
import threading
import time

TIMEOUT = 20


def fetch(codex):
    """(result, error message) of account/rateLimits/read."""
    try:
        p = subprocess.Popen([codex, "app-server"], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    except OSError as e:
        return None, str(e)
    timer = threading.Timer(TIMEOUT, p.kill)
    timer.start()

    def send(msg):
        p.stdin.write(json.dumps(msg) + "\n")
        p.stdin.flush()

    try:
        send({"id": 1, "method": "initialize", "params": {
            "clientInfo": {"name": "codex-plugin-cc", "version": "1"}}})
        for line in p.stdout:
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if not isinstance(msg, dict) or msg.get("id") not in (1, 2) or "method" in msg:
                continue  # notifications and server requests
            if msg.get("error"):
                err = msg["error"]
                return None, str(err.get("message") if isinstance(err, dict) else err)
            if msg["id"] == 1:
                send({"method": "initialized"})
                send({"id": 2, "method": "account/rateLimits/read"})
            else:
                return msg.get("result") or {}, ""
        return None, "codex app-server gave no answer"
    except OSError as e:
        return None, str(e)
    finally:
        timer.cancel()
        p.kill()
        p.wait()


def window_name(mins):
    if not mins:
        return "limit"
    if mins == 10080:
        return "weekly"
    if mins % 1440 == 0:
        return "%d-day" % (mins // 1440)
    if mins % 60 == 0:
        return "%d-hour" % (mins // 60)
    return "%d-minute" % mins


def until(ts, now):
    mins = max(0, int(ts - now) // 60)
    days, hours, mins = mins // 1440, mins % 1440 // 60, mins % 60
    if days:
        return "%dd %dh" % (days, hours)
    return "%dh %02dm" % (hours, mins) if hours else "%dm" % mins


def render(result, now):
    main = result.get("rateLimits") or {}
    limits = result.get("rateLimitsByLimitId") or {}
    limits = [v for v in limits.values() if isinstance(v, dict)] or [main]
    lines = []
    for lim in limits:
        prefix = ""
        if len(limits) > 1:
            prefix = "%s " % (lim.get("limitName") or lim.get("limitId") or "")
        for key in ("primary", "secondary"):
            win = lim.get(key)
            if not isinstance(win, dict) or win.get("usedPercent") is None:
                continue
            left = max(0, min(100, 100 - win["usedPercent"]))
            bar = "#" * int(round(left / 5.0))
            line = "%-14s [%-20s] %3d%% left" % (
                prefix + window_name(win.get("windowDurationMins")), bar, left)
            if win.get("resetsAt"):
                line += " · resets in %s (%s)" % (
                    until(win["resetsAt"], now),
                    time.strftime("%a %d %b %H:%M", time.localtime(win["resetsAt"])))
            lines.append(line)
    if not lines:
        lines.append("Codex reported no usage windows for this account.")
    credits = main.get("credits") or {}
    if credits.get("unlimited"):
        lines.append("Credits: unlimited")
    elif credits.get("hasCredits"):
        lines.append("Credits: %s" % credits.get("balance"))
    resets = (result.get("rateLimitResetCredits") or {}).get("availableCount")
    if resets:
        lines.append("Free limit resets available: %d (use them from Codex itself)" % resets)
    if result.get("ordinaryUsageAllowed") is False or main.get("rateLimitReachedType"):
        lines.append("Limit reached: new Codex runs may fail until the reset.")
    plan = main.get("planType")
    return "Codex quota%s\n%s" % (" (%s plan)" % plan if plan else "", "\n".join(lines))


def main():
    result, err = fetch(sys.argv[1] if len(sys.argv) > 1 else "codex")
    if result is None:
        print("[codex] error: could not read the quota: %s" % err, file=sys.stderr)
        return 3
    print(render(result, time.time()))
    return 0


if __name__ == "__main__":
    sys.exit(main())

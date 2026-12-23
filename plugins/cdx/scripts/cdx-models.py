#!/usr/bin/env python3
"""Format Codex's model catalog for /cdx:models.

Reads the JSON printed by `codex debug models` (or the cached
~/.codex/models_cache.json) on stdin and prints a table: model slug,
display name, supported reasoning-effort levels (default marked with *),
and Codex's own one-line description, plus a note for each listed model
(and the configured one, even if hidden) that has a retirement date. Models Codex hides from its picker
are left out unless argv[1] == "1" (--all). argv[2] is the path of
Codex's config.toml; its `model` / `model_reasoning_effort` are shown as
the current defaults. argv[3] == "brief" prints one compact line per model
instead, for Claude's context.
"""
import json
import re
import sys


def configured(path):
    out = {}
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                if line.lstrip().startswith("["):
                    break  # only top-level keys
                m = re.match(r'\s*(model|model_reasoning_effort)\s*=\s*"([^"]*)"', line)
                if m:
                    out[m.group(1)] = m.group(2)
    except OSError:
        pass
    return out


def main():
    show_all = (sys.argv[1:2] or ["0"])[0] == "1"
    cfg = configured((sys.argv[2:3] or [""])[0])
    brief = sys.argv[3:4] == ["brief"]
    try:
        data = json.load(sys.stdin)
    except ValueError:
        print("error: could not parse Codex's model catalog", file=sys.stderr)
        return 1
    models = data.get("models", data) if isinstance(data, dict) else data
    rows = []
    hidden = 0
    retiring = []
    for m in models if isinstance(models, list) else []:
        if not isinstance(m, dict) or not m.get("slug"):
            continue
        hide = m.get("visibility") == "hide" and not show_all
        up = m.get("upgrade")
        if isinstance(up, dict) and up.get("retirement_at") and (
                not hide or m["slug"] == cfg.get("model")):
            retiring.append((m["slug"], str(up["retirement_at"])[:10], up.get("model") or ""))
        if hide:
            hidden += 1
            continue
        default = m.get("default_reasoning_level") or ""
        levels = [r.get("effort") for r in m.get("supported_reasoning_levels") or []
                  if isinstance(r, dict) and r.get("effort")]
        eff = ",".join((l + "*") if l == default else l for l in levels)
        slug = m["slug"] + (" (current)" if m["slug"] == cfg.get("model") else "")
        rows.append((slug, m.get("display_name") or "", eff, m.get("description") or ""))
    if not rows:
        print("no models found")
        return 1
    if brief:
        print("Codex models available to this account (effort levels, * = model default):")
        for slug, _, eff, desc in rows:
            print("- %s: %s. %s" % (slug, eff or "no effort levels", desc))
        for slug, date, new in retiring:
            print("- %s retires on %s%s." % (slug, date, "; use %s instead" % new if new else ""))
        print("Without --model / --effort Codex uses: %s, effort %s." % (
            cfg.get("model", "its own default model"),
            cfg.get("model_reasoning_effort", "the model's default")))
        return 0
    w1 = max(len(r[0]) for r in rows)
    w2 = max(len(r[1]) for r in rows)
    w3 = max(len("EFFORT (*default)"), max(len(r[2]) for r in rows))
    print("%-*s  %-*s  %-*s  %s" % (w1, "MODEL", w2, "NAME", w3, "EFFORT (*default)", "DESCRIPTION"))
    for r in rows:
        print("%-*s  %-*s  %-*s  %s" % (w1, r[0], w2, r[1], w3, r[2], r[3]))
    print()
    for slug, date, new in retiring:
        print("%s retires on %s%s." % (slug, date, "; use %s instead" % new if new else ""))
    if cfg:
        print("Configured default: model %s, effort %s (~/.codex/config.toml)." % (
            cfg.get("model", "(codex default)"), cfg.get("model_reasoning_effort", "(model default)")))
    if hidden:
        print("%d hidden/legacy model%s not shown (use --all)." % (hidden, "" if hidden == 1 else "s"))
    print("Use with --model <MODEL> [--effort <level>]. Omit both to use the configured default.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Connect Claude Code to Clawd Island, or disconnect it.

    hooks.py install     add the island's hook to ~/.claude/settings.json
    hooks.py uninstall   remove it again
    hooks.py status      say whether it is connected

The hook only forwards each event's JSON to the island over a local socket.
It prints nothing and always exits 0, so it cannot change what Claude does.
"""
import json
import os
import shutil
import sys

SETTINGS = os.path.expanduser(os.environ.get("CLAUDE_SETTINGS", "~/.claude/settings.json"))
HOOK = os.path.expanduser("~/.claude/clawd-island/clawd-hook")
MARKER = "clawd-island/clawd-hook"
EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
          "Notification", "Stop", "PreCompact", "SessionEnd"]
TOOL_EVENTS = {"PreToolUse", "PostToolUse"}


def load():
    if not os.path.exists(SETTINGS):
        return {}
    with open(SETTINGS) as f:
        text = f.read()
    return json.loads(text) if text.strip() else {}


def save(settings):
    os.makedirs(os.path.dirname(SETTINGS), exist_ok=True)
    backup = SETTINGS + ".before-clawd-island"
    if os.path.exists(SETTINGS) and not os.path.exists(backup):
        shutil.copy2(SETTINGS, backup)
    tmp = SETTINGS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(settings, f, indent=2, ensure_ascii=False)
        f.write("\n")
    if os.path.exists(SETTINGS):
        shutil.copymode(SETTINGS, tmp)
    os.replace(tmp, SETTINGS)


def is_ours(group):
    return any(MARKER in h.get("command", "") for h in group.get("hooks", []))


def strip(settings):
    hooks = settings.get("hooks", {})
    for event in list(hooks):
        hooks[event] = [g for g in hooks[event] if not is_ours(g)]
        if not hooks[event]:
            del hooks[event]
    if not hooks:
        settings.pop("hooks", None)


def connected(settings):
    hooks = settings.get("hooks", {})
    return [e for e in EVENTS if any(is_ours(g) for g in hooks.get(e, []))]


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    settings = load()
    if action == "install":
        strip(settings)
        hooks = settings.setdefault("hooks", {})
        for event in EVENTS:
            group = {"hooks": [{"type": "command", "command": HOOK, "timeout": 5}]}
            if event in TOOL_EVENTS:
                group = {"matcher": "*", **group}
            hooks.setdefault(event, []).append(group)
        save(settings)
        print(f"Connected: {len(EVENTS)} hook events in {SETTINGS}")
    elif action == "uninstall":
        strip(settings)
        save(settings)
        print(f"Disconnected: removed the island's hooks from {SETTINGS}")
    elif action == "status":
        found = connected(settings)
        print(f"Connected ({len(found)}/{len(EVENTS)} events)" if found else "Not connected")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()

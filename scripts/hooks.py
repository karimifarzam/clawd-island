#!/usr/bin/env python3
"""Connect Claude Code, Codex and Antigravity to Clawd Island, or disconnect them.

    hooks.py install     add the island's hook to each of them that is on this Mac
    hooks.py uninstall   remove it from all of them
    hooks.py status      say which are connected

    Claude Code   ~/.claude/settings.json
    Codex         ~/.codex/hooks.json          (or $CODEX_HOME/hooks.json)
    Antigravity   ~/.gemini/config/hooks.json  (the app, the IDE and the CLI all read it)

The hook only forwards each event's JSON to the island over a local socket and always
exits 0, so it cannot change what an agent does. For Claude Code and Codex it prints
nothing; Antigravity expects an answer, and gets the one that leaves things as they were.
"""
import json
import os
import re
import shlex
import shutil
import sys

HOME = os.path.expanduser("~")
HOOK = os.path.join(HOME, ".claude", "clawd-island", "clawd-hook")
MARKER = "clawd-island/clawd-hook"

CLAUDE_FILE = os.path.expanduser(os.environ.get("CLAUDE_SETTINGS", "~/.claude/settings.json"))
CLAUDE_EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                 "Notification", "Stop", "PreCompact", "SessionEnd"]
CLAUDE_TOOL_EVENTS = {"PreToolUse", "PostToolUse"}

CODEX_HOME = os.path.expanduser(os.environ.get("CODEX_HOME") or "~/.codex")
CODEX_FILE = os.path.join(CODEX_HOME, "hooks.json")
CODEX_EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
                "PreCompact", "Stop", "Interrupt", "SubagentStart", "SubagentStop", "SessionEnd"]
CODEX_TOOL_EVENTS = {"PreToolUse", "PermissionRequest", "PostToolUse"}

GEMINI = os.path.join(HOME, ".gemini")
ANTIGRAVITY_FILE = os.path.expanduser(os.environ.get("ANTIGRAVITY_HOOKS", os.path.join(GEMINI, "config", "hooks.json")))
ANTIGRAVITY_NAME = "clawd-island"
ANTIGRAVITY_TOOL_EVENTS = ["PreToolUse", "PostToolUse"]
ANTIGRAVITY_EVENTS = ["SessionStart", "PreInvocation", "Stop"]


# MARK: Files

def load(path):
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        text = f.read()
    if not text.strip():
        return {}
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("it isn't a JSON object")
    return data


def backup_of(path):
    return path + ".before-clawd-island"


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # Keep the file as it was before the island ever touched it (and only that).
    if os.path.exists(path) and not os.path.exists(backup_of(path)):
        with open(path) as f:
            if MARKER not in f.read():
                shutil.copy2(path, backup_of(path))
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    if os.path.exists(path):
        shutil.copymode(path, tmp)
    os.replace(tmp, path)


def save_or_remove(path, data):
    """Saves `data`, unless it is empty and the file was only ever ours: then the file goes."""
    if not data and os.path.exists(path) and not os.path.exists(backup_of(path)):
        os.remove(path)
    elif os.path.exists(path):
        save(path, data)


def command(*args):
    return " ".join(shlex.quote(a) for a in (HOOK,) + args)


# MARK: Claude Code and Codex: {"hooks": {"Event": [{"matcher"?, "hooks": [handler]}]}}

def is_ours(group):
    return isinstance(group, dict) and any(MARKER in h.get("command", "") for h in group.get("hooks", []) if isinstance(h, dict))


def strip_groups(data):
    hooks = data.get("hooks", {})
    if not isinstance(hooks, dict):
        return
    for event in list(hooks):
        if isinstance(hooks[event], list):
            hooks[event] = [g for g in hooks[event] if not is_ours(g)]
            if not hooks[event]:
                del hooks[event]
    if not hooks:
        data.pop("hooks", None)


def add_groups(data, events, tool_events, cmd, timeout):
    strip_groups(data)
    hooks = data.setdefault("hooks", {})
    for event in events:
        group = {"hooks": [{"type": "command", "command": cmd, "timeout": timeout}]}
        if event in tool_events:
            group = {"matcher": "*", **group}
        hooks.setdefault(event, []).append(group)


def connected_groups(data, events):
    hooks = data.get("hooks", {})
    return [e for e in events if any(is_ours(g) for g in hooks.get(e, []))]


# MARK: Antigravity: {"<hook name>": {"PreToolUse": [{"matcher", "hooks": [handler]}], "Stop": [handler]}}

def antigravity_entry():
    entry = {}
    for event in ANTIGRAVITY_TOOL_EVENTS:
        entry[event] = [{"matcher": "*", "hooks": [
            {"type": "command", "command": command("antigravity", event), "timeout": 5}]}]
    for event in ANTIGRAVITY_EVENTS:
        # Lifecycle events take their handlers directly, without a matcher.
        entry[event] = [{"type": "command", "command": command("antigravity", event), "timeout": 5}]
    return entry


# MARK: The three agents

def codex_present():
    return (os.path.isdir(CODEX_HOME) or shutil.which("codex") is not None
            or os.path.isdir("/Applications/Codex.app") or os.path.isdir(os.path.join(HOME, "Applications/Codex.app")))


def antigravity_present():
    homes = ["antigravity", "antigravity-cli", "antigravity-ide"]
    return (any(os.path.isdir(os.path.join(GEMINI, h)) for h in homes) or os.path.exists(ANTIGRAVITY_FILE)
            or os.path.isdir("/Applications/Antigravity.app") or shutil.which("agy") is not None)


def claude(action):
    data = load(CLAUDE_FILE)
    if action == "install":
        add_groups(data, CLAUDE_EVENTS, CLAUDE_TOOL_EVENTS, command(), 5)
        save(CLAUDE_FILE, data)
        return f"connected: {len(CLAUDE_EVENTS)} hook events in {CLAUDE_FILE}"
    if action == "uninstall":
        strip_groups(data)
        if os.path.exists(CLAUDE_FILE):
            save(CLAUDE_FILE, data)
        return "disconnected"
    found = connected_groups(data, CLAUDE_EVENTS)
    return f"connected ({len(found)}/{len(CLAUDE_EVENTS)} events)" if found else "not connected"


def codex(action):
    data = load(CODEX_FILE)
    if action == "install":
        add_groups(data, CODEX_EVENTS, CODEX_TOOL_EVENTS, command("codex"), 3)
        save(CODEX_FILE, data)
        note = ""
        config = os.path.join(CODEX_HOME, "config.toml")
        if os.path.exists(config) and re.search(r"^\s*\[\[?hooks[\].]", open(config).read(), re.M):
            note = " Your config.toml has hooks of its own, so Codex will warn that this folder uses both."
        return (f"connected: {len(CODEX_EVENTS)} hook events in {CODEX_FILE}. "
                "Codex runs new hooks only once you trust them: in Codex, run /hooks "
                "(or open Settings > Hooks in the app) and trust the Clawd Island hooks." + note)
    if action == "uninstall":
        strip_groups(data)
        save_or_remove(CODEX_FILE, data)
        return "disconnected"
    found = connected_groups(data, CODEX_EVENTS)
    return f"connected ({len(found)}/{len(CODEX_EVENTS)} events)" if found else "not connected"


def antigravity(action):
    data = load(ANTIGRAVITY_FILE)
    if action == "install":
        data[ANTIGRAVITY_NAME] = antigravity_entry()
        save(ANTIGRAVITY_FILE, data)
        return (f"connected: {len(ANTIGRAVITY_TOOL_EVENTS) + len(ANTIGRAVITY_EVENTS)} hook events in "
                f"{ANTIGRAVITY_FILE}. Restart Antigravity to load them.")
    if action == "uninstall":
        data.pop(ANTIGRAVITY_NAME, None)
        save_or_remove(ANTIGRAVITY_FILE, data)
        return "disconnected"
    return "connected" if ANTIGRAVITY_NAME in data else "not connected"


AGENTS = [
    ("Claude Code", claude, lambda: True),
    ("Codex", codex, codex_present),
    ("Antigravity", antigravity, antigravity_present),
]


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action not in ("install", "uninstall", "status"):
        sys.exit(__doc__)
    failed = False
    for name, run, present in AGENTS:
        if action == "install" and not present():
            print(f"{name}: not on this Mac, skipped (run the installer again once it is)")
            continue
        try:
            print(f"{name}: {run(action)}")
        except (ValueError, OSError) as error:
            failed = True
            path = {"Claude Code": CLAUDE_FILE, "Codex": CODEX_FILE, "Antigravity": ANTIGRAVITY_FILE}[name]
            print(f"{name}: left alone, because {path} couldn't be read or written ({error})")
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()

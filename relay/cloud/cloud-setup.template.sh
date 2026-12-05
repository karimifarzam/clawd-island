#!/bin/bash
# Clawd Island via your own Cloudflare relay: lets Claude Code sessions in this cloud
# environment show up on your Mac.
#
# Paste this as the environment's setup script, and add __HOST__ to its allowed domains.
# It installs a Claude Code hook that sends a short, encrypted summary of what each session
# is doing to your relay, which only your Mac listens to. The relay sees scrambled text
# and nothing else. Sessions themselves are not changed.

mkdir -p ~/.claude

cat > ~/.claude/clawd-relay.py <<'CLAWD_RELAY'
#!/usr/bin/env python3
"""Sends one Claude Code hook event, trimmed and encrypted, to your Clawd relay on Cloudflare.
Runs as an async hook: it never delays Claude and never prints anything."""
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

RELAY = "__URL__/t/__TOPIC__"
KEY = "__KEY__"
# Ordinary tool calls go out at most this often per session (seconds). The relay's free plan
# allows 100,000 requests a day, so this only smooths out bursts.
QUIET = 3
ALWAYS = ("TodoWrite", "TaskCreate", "TaskUpdate", "AskUserQuestion", "ExitPlanMode")


def clip(value, length=100):
    return value[:length] if isinstance(value, str) else value


def title_from(transcript):
    """Claude Code records the session's title in its transcript; the newest is near the end."""
    try:
        with open(transcript, "rb") as f:
            f.seek(0, os.SEEK_END)
            f.seek(max(0, f.tell() - 300_000))
            found = re.findall(r'"customTitle":("(?:[^"\\]|\\.)*")', f.read().decode("utf-8", "ignore"))
        return json.loads(found[-1]) if found else ""
    except Exception:
        return ""


def main():
    try:
        event = json.load(sys.stdin)
    except Exception:
        return
    name = event.get("hook_event_name", "")
    session = event.get("session_id", "")
    if not session:
        return
    tool = event.get("tool_name", "")

    stamp = "/tmp/clawd-relay-" + re.sub(r"[^A-Za-z0-9-]", "", session)[:64]
    important = name != "PreToolUse" or tool in ALWAYS or tool.endswith("update_plan")
    if not important:
        try:
            if time.time() - os.path.getmtime(stamp) < QUIET:
                return
        except OSError:
            pass
    try:
        open(stamp, "w").close()
    except OSError:
        pass

    out = {
        "session_id": "cloud-" + session,
        "hook_event_name": name,
        "cwd": event.get("cwd", ""),
        "_env": {"entry": "cloud"},
    }
    if tool:
        source = event.get("tool_input") or {}
        kept = {}
        for key in ("description", "command", "file_path", "notebook_path", "pattern", "query",
                    "url", "skill", "subject", "taskId", "status", "advance", "start", "done"):
            if key in source:
                kept[key] = clip(source[key])
        for key in ("todos", "items"):
            if isinstance(source.get(key), list):
                kept[key] = [
                    {"content": clip(i.get("content") or i.get("subject") or "", 90), "status": i.get("status", "pending")}
                    for i in source[key][:16] if isinstance(i, dict)
                ]
        out["tool_name"] = tool
        out["tool_input"] = kept
    for key in ("message", "notification_type"):
        if event.get(key):
            out[key] = clip(event[key], 160)
    title = title_from(event.get("transcript_path", ""))
    if title:
        out["title"] = clip(title, 120)
    # The session's own id on claude.ai, if the environment says what it is, so a click can open it.
    for key, value in os.environ.items():
        if "SESSION" in key and re.fullmatch(r"(cse|session)_[A-Za-z0-9_-]{6,80}", value or ""):
            out["_env"]["remote"] = value
            break

    sealed = subprocess.run(
        ["openssl", "enc", "-aes-256-cbc", "-pbkdf2", "-iter", "10000", "-md", "sha256", "-salt",
         "-pass", "env:CLAWD_KEY", "-base64", "-A"],
        input=json.dumps(out, separators=(",", ":")).encode(), capture_output=True,
        env={**os.environ, "CLAWD_KEY": KEY}, timeout=5)
    if sealed.returncode != 0 or len(sealed.stdout) > 8000:
        return
    # Events a Mac that was asleep should still see later are kept on the relay for two hours.
    url = RELAY + ("?keep=1" if important else "")
    # Cloudflare turns away Python's default client name (error 1010), so it gets its own.
    request = urllib.request.Request(url, data=sealed.stdout, method="POST",
                                     headers={"Content-Type": "text/plain", "User-Agent": "clawd-relay/1"})
    urllib.request.urlopen(request, timeout=6).read()


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
CLAWD_RELAY

# Add the hook to this environment's Claude Code settings, keeping anything already there.
python3 - <<'CLAWD_SETTINGS' || true
import json
import os

path = os.path.expanduser("~/.claude/settings.json")
try:
    with open(path) as f:
        settings = json.load(f)
except Exception:
    settings = {}
hooks = settings.setdefault("hooks", {})
for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "Notification", "Stop", "SessionEnd"]:
    others = [g for g in hooks.get(event, [])
              if not any("clawd-relay" in h.get("command", "") for h in g.get("hooks", []))]
    group = {"hooks": [{"type": "command", "command": "python3 ~/.claude/clawd-relay.py", "timeout": 10, "async": True}]}
    if event == "PreToolUse":
        group = {"matcher": "*", **group}
    hooks[event] = others + [group]
with open(path, "w") as f:
    json.dump(settings, f, indent=2)
CLAWD_SETTINGS

exit 0

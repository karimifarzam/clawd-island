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
__HOOK__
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

python3 ~/.claude/clawd-relay.py check claude quick || true

exit 0

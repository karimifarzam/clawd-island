#!/bin/bash
# Clawd Island via your own Cloudflare relay: lets Codex cloud tasks in this environment show
# up on your Mac.
#
# Paste this as the environment's setup script (Settings › Codex Cloud › Environments › Edit).
# Then turn agent internet access on, add __HOST__ to its domain allowlist, and allow POST
# requests: the hook runs while the agent works, after setup.
#
# It installs a Codex hook that sends a short, encrypted summary of what each task is doing to
# your relay, which only your Mac listens to. The relay sees scrambled text and nothing else.
# Tasks themselves are not changed: the hook prints nothing and always succeeds.
#
# The hook goes in Codex's system hooks file (/etc/codex/hooks.json). Codex treats hooks from
# there as managed by whoever set up the machine, here you, through this script, so a fresh
# container runs them without the /hooks review it asks for on your own computer.

HOOK="$HOME/.codex/clawd-relay.py"
mkdir -p "$HOME/.codex"

cat > "$HOOK" <<'CLAWD_RELAY'
__HOOK__
CLAWD_RELAY
chmod 755 "$HOOK"

# Add the hook to the system hooks file, keeping anything already there.
TMP=$(mktemp)
python3 - "$HOOK" "$TMP" <<'CLAWD_HOOKS' || true
import json
import sys

hook, out = sys.argv[1], sys.argv[2]
try:
    with open("/etc/codex/hooks.json") as f:
        settings = json.load(f)
except Exception:
    settings = {}
hooks = settings.setdefault("hooks", {})
command = "python3 " + hook + " codex"
for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
              "PreCompact", "Stop", "Interrupt", "SubagentStart", "SubagentStop", "SessionEnd"]:
    others = [g for g in hooks.get(event, [])
              if not any("clawd-relay" in h.get("command", "") for h in g.get("hooks", []))]
    group = {"hooks": [{"type": "command", "command": command, "timeout": 10}]}
    if event in ("PreToolUse", "PermissionRequest", "PostToolUse"):
        group = {"matcher": "*", **group}
    hooks[event] = others + [group]
with open(out, "w") as f:
    json.dump(settings, f, indent=2)
CLAWD_HOOKS

if [ -s "$TMP" ]; then
    if [ "$(id -u)" = 0 ]; then
        mkdir -p /etc/codex && cp "$TMP" /etc/codex/hooks.json && chmod 644 /etc/codex/hooks.json
    else
        sudo -n mkdir -p /etc/codex && sudo -n cp "$TMP" /etc/codex/hooks.json && sudo -n chmod 644 /etc/codex/hooks.json
    fi || echo "Clawd Island: couldn't write /etc/codex/hooks.json, so this environment's tasks won't show up on the island."
fi
rm -f "$TMP"

# Setup has internet access whatever the agent is allowed, so this shows only that the relay
# and your Mac are there. Whether the agent's own access lets the hook through shows on the island.
python3 "$HOOK" check codex quick || true

exit 0

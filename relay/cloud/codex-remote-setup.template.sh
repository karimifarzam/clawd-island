#!/bin/bash
# Clawd Island via your own Cloudflare relay: lets Codex sessions on another machine of yours
# (a server you work on over SSH, a dev box) show up on your Mac's island.
#
# Run this on that machine, once. It is not for Codex cloud tasks: in those the agent runs on
# OpenAI's servers and the cloud machine only runs its commands, so no hook is run there.
#
# It installs a Codex hook that sends a short, encrypted summary of what each session is doing
# to your relay at __HOST__, which only your Mac listens to. The relay sees scrambled text and
# nothing else. Sessions themselves are not changed: the hook prints nothing and always succeeds.
# Codex runs new hooks only once you trust them: afterwards, run /hooks in Codex on this
# machine and trust the Clawd Island hooks.

CODEX="${CODEX_HOME:-$HOME/.codex}"
HOOK="$CODEX/clawd-relay.py"
mkdir -p "$CODEX"
for tool in python3 openssl; do
    command -v "$tool" >/dev/null || echo "Clawd Island: this machine has no $tool, which the hook needs."
done

cat > "$HOOK" <<'CLAWD_RELAY'
__HOOK__
CLAWD_RELAY
chmod 755 "$HOOK"

# Add the hook to Codex's hooks file, keeping anything already there.
python3 - "$HOOK" "$CODEX/hooks.json" <<'CLAWD_HOOKS' || true
import json
import shlex
import sys

hook, path = sys.argv[1], sys.argv[2]
try:
    with open(path) as f:
        settings = json.load(f)
except Exception:
    settings = {}
hooks = settings.setdefault("hooks", {})
command = "python3 " + shlex.quote(hook) + " codex"
for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
              "PreCompact", "Stop", "Interrupt", "SubagentStart", "SubagentStop", "SessionEnd"]:
    others = [g for g in hooks.get(event, [])
              if not any("clawd-relay" in h.get("command", "") for h in g.get("hooks", []))]
    group = {"hooks": [{"type": "command", "command": command, "timeout": 10}]}
    if event in ("PreToolUse", "PermissionRequest", "PostToolUse"):
        group = {"matcher": "*", **group}
    hooks[event] = others + [group]
with open(path, "w") as f:
    json.dump(settings, f, indent=2)
print("Clawd Island: hooks added to " + path + ". Now run /hooks in Codex here and trust them.")
CLAWD_HOOKS

# (No "exit" at the end: pasted into a terminal, that would close it before you could read this.)
python3 "$HOOK" check codex || true

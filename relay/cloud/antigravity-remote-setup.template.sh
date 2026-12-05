#!/bin/bash
# Clawd Island via your own Cloudflare relay: lets Antigravity conversations that run on another
# machine of yours show up on your Mac's island: a machine you reach from the Antigravity app
# with "SSH Host", or one where you run the Antigravity CLI.
#
# Run this on that machine, once. It is not for Remote Agents (conversations run "Remote", in
# Google's cloud): there the agent itself runs on Google's side, only its commands run in the
# cloud machine, and no hook is ever run, so those conversations can't be shown.
#
# It says what it did, and tries the relay: if that works, Gemini's sparkle shows on your Mac's
# island for a few seconds.
#
# It installs an Antigravity hook that sends a short, encrypted summary of what each
# conversation is doing to your relay at __HOST__, which only your Mac listens to. The relay
# sees scrambled text and nothing else. Conversations themselves are not changed: before a tool
# call the hook answers "allow", which hands the call on to Antigravity's own permission rules.

HOOK="$HOME/.gemini/clawd-relay.py"
mkdir -p "$HOME/.gemini/config"
for tool in python3 openssl; do
    command -v "$tool" >/dev/null || echo "Clawd Island: this machine has no $tool, which the hook needs."
done

cat > "$HOOK" <<'CLAWD_RELAY'
__HOOK__
CLAWD_RELAY
chmod 755 "$HOOK"

# Add the hook to Antigravity's hooks file, under a name of its own, keeping anything already there.
python3 - "$HOOK" <<'CLAWD_HOOKS' || true
import json
import os
import sys

hook = sys.argv[1]
path = os.path.expanduser("~/.gemini/config/hooks.json")
try:
    with open(path) as f:
        settings = json.load(f)
except Exception:
    settings = {}
entry = {}
for event in ["PreToolUse", "PostToolUse"]:
    entry[event] = [{"matcher": "*", "hooks": [
        {"type": "command", "command": "python3 " + hook + " antigravity " + event, "timeout": 10}]}]
for event in ["SessionStart", "PreInvocation", "Stop"]:
    entry[event] = [{"type": "command", "command": "python3 " + hook + " antigravity " + event, "timeout": 10}]
settings["clawd-island-relay"] = entry
with open(path, "w") as f:
    json.dump(settings, f, indent=2)
print("Clawd Island: hooks added to " + path + ". They apply to conversations started from now on.")
CLAWD_HOOKS

# (No "exit" at the end: pasted into a terminal, that would close it before you could read this.)
python3 "$HOOK" check antigravity || true

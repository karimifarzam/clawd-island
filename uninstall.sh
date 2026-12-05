#!/bin/bash
# Removes Clawd Island completely: the login item, the app, and the hooks in Claude Code,
# Codex and Antigravity.
# A copy of this script ships inside the app (Contents/Resources), so it works from there too.
set -uo pipefail
cd "$(dirname "$0")"

HOOKS=scripts/hooks.py
[ -f "$HOOKS" ] || HOOKS=hooks.py

LABEL=local.clawd.island
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
pkill -x ClawdIsland 2>/dev/null
python3 "$HOOKS" uninstall
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/Clawd Island.app" "$HOME/.claude/clawd-island"
echo "Clawd Island removed."

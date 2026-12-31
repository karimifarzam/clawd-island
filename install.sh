#!/bin/bash
# Installs Clawd Island into ~/Applications, starts it now and at every login,
# and connects Claude Code, Codex and Antigravity (those on this Mac) to it. Safe to run
# again after a rebuild, or after installing another of them.
set -euo pipefail
cd "$(dirname "$0")"

LABEL=local.clawd.island
DEST="$HOME/Applications/Clawd Island.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

# Build if there is no build yet, or anything it is made from has changed since.
BUILT="build/Clawd Island.app/Contents/MacOS/ClawdIsland"
if [ ! -x "$BUILT" ] || [ -n "$(find Sources web hook scripts build.sh uninstall.sh -newer "$BUILT" -print -quit)" ]; then
    ./build.sh
fi

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x ClawdIsland 2>/dev/null || true

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
rm -rf "$DEST"
cp -R "build/Clawd Island.app" "$DEST"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$DEST/Contents/MacOS/ClawdIsland</string></array>
    <key>RunAtLoad</key><true/>
    <!-- Restart after a crash, but stay quit when quit from the island's menu. -->
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST

sleep 0.5
launchctl bootstrap "gui/$(id -u)" "$PLIST"
python3 scripts/hooks.py install || echo "Some agents were left unconnected; see above."
echo "Installed: $DEST (starts at login)"

#!/bin/bash
# Builds "Clawd Island.app" into ./build. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

# The standalone Command Line Tools work even before Xcode's licence has been accepted.
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

APP="build/Clawd Island.app"
BIN="$APP/Contents/MacOS"
rm -rf "$APP"
mkdir -p "$BIN" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o "$BIN/ClawdIsland"
clang -O2 -Wall -target arm64-apple-macos14.0 hook/clawd-hook.c -o "$BIN/clawd-hook"

if [ ! -f build/AppIcon.icns ]; then
    swiftc -O scripts/make-icon.swift -o build/make-icon
    build/make-icon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
    rm -rf build/make-icon build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Ship the uninstaller with the app, so it can be removed without this folder.
cp scripts/hooks.py uninstall.sh "$APP/Contents/Resources/"
# The page that shows every agent in the browser.
cp -R web "$APP/Contents/Resources/web"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.clawd.island</string>
    <key>CFBundleName</key><string>Clawd Island</string>
    <key>CFBundleDisplayName</key><string>Clawd Island</string>
    <key>CFBundleExecutable</key><string>ClawdIsland</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - "$BIN/clawd-hook" >/dev/null 2>&1
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $APP"

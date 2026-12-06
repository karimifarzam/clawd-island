#!/bin/bash
# Builds the iPhone app for the simulator and photographs its Sessions screen with sample sessions.
set -euo pipefail
OUT="$PWD/mac-check-out"
mkdir -p "$OUT"
cd ios
brew install xcodegen > /dev/null 2>&1 || brew install xcodegen
xcodegen generate --quiet
xcodebuild -version
set +e
xcodebuild -project ClawdIsland.xcodeproj -scheme ClawdIsland -sdk iphonesimulator -configuration Debug \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build > "$OUT/xcodebuild.log" 2>&1
status=$?
set -e
grep -E "error:|warning:.*(ClawdSprite|ClawdLiveActivity|ClawdActivityAttributes|Pairing|ClawdIslandApp|Sessions|SessionSummary)" "$OUT/xcodebuild.log" | sort -u | head -40 || true
tail -3 "$OUT/xcodebuild.log"
[ $status -eq 0 ] || exit $status
APP=$(find build/Build/Products -maxdepth 2 -name "ClawdIsland.app" | head -1)
echo "Built $APP"

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = [d for runtime, ds in json.load(sys.stdin)["devices"].items() if "iOS" in runtime for d in ds]
pro = [d for d in devices if re.search(r"iPhone 1[5-9] Pro$", d["name"])]
print((pro or devices)[-1]["udid"])')
xcrun simctl list devices | grep "$UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl install "$UDID" "$APP"
BUNDLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")
sleep 5

shoot() { xcrun simctl io "$UDID" screenshot "$OUT/$1.png" > /dev/null 2>&1 || echo "no screenshot $1"; }
# Settings, which the app is left for, takes half a minute to open the first time: open it once now.
xcrun simctl launch "$UDID" com.apple.Preferences > /dev/null
sleep 20
shoot "warm"
# Before the Mac has been heard from: the app's first screen, as it was.
xcrun simctl launch "$UDID" "$BUNDLE" > /dev/null
sleep 6
shoot 0-first-launch
# Five sample sessions arrive with a still of the activity: the list, then the bottom of it.
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" -previewStill waiting -previewAgent codex > /dev/null
sleep 7
shoot 1-sessions
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" -previewStill waiting -previewAgent codex -previewScrollToEnd YES > /dev/null
sleep 8
shoot 2-sessions-end
# The island, from the Home Screen.
xcrun simctl launch "$UDID" com.apple.Preferences > /dev/null
sleep 4
shoot 3-island
# Opened again with no arguments: the list is read from the activity (and the saved copy).
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" > /dev/null
sleep 6
shoot 4-reopened

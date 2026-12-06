#!/bin/bash
# Builds the iPhone app for the simulator, plays its preview (which ends with the figure
# resting), leaves the app so the island shows the activity, and screenshots it every second.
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
grep -E "error:|warning:.*(ClawdSprite|ClawdLiveActivity|ClawdActivityAttributes|Pairing|ClawdIslandApp)" "$OUT/xcodebuild.log" | sort -u | head -40 || true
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
xcrun simctl launch "$UDID" "$BUNDLE" -playPreview
T0=$(date +%s)
sleep 1
shoot "app"
xcrun simctl launch "$UDID" com.apple.Preferences > /dev/null   # leave the app: the island shows the activity
# Named by seconds since the preview started: 2 thinking, then working, needs you, working, done, resting from 19, gone at 24.
echo "Left the app after $(( $(date +%s) - T0 ))s"
while [ $(( $(date +%s) - T0 )) -lt 34 ]; do shoot "t$(printf %02d $(( $(date +%s) - T0 )))"; done

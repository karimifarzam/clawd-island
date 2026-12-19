#!/bin/bash
# Builds the iPhone app for the simulator and screenshots its notices.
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
grep -E "error:|warning:.*(Pairing|ClawdIslandApp|Sessions|PhoneReport|ClawdActivityAttributes)\.swift" "$OUT/xcodebuild.log" | sort -u | head -40 || true
tail -3 "$OUT/xcodebuild.log"
[ $status -eq 0 ] || exit $status
APP=$(find build/Build/Products -maxdepth 2 -name "ClawdIsland.app" | head -1)
echo "Built $APP"
/usr/libexec/PlistBuddy -c "Print :UIBackgroundModes" "$APP/Info.plist"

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
running() { xcrun simctl spawn "$UDID" launchctl list | grep -q "$BUNDLE" && echo "$1: the app is running" || { echo "$1: the app is NOT running"; exit 1; }; }

xcrun simctl launch "$UDID" "$BUNDLE"
sleep 6; shoot "1-first-launch"; running "first launch"
xcrun simctl terminate "$UDID" "$BUNDLE"

xcrun simctl launch "$UDID" "$BUNDLE" -previewPairAgain sent -previewStill working
sleep 8; shoot "2-new-code-sent"; running "new code sent"
xcrun simctl terminate "$UDID" "$BUNDLE"

xcrun simctl launch "$UDID" "$BUNDLE" -previewPairAgain YES -previewStill resting
sleep 8; shoot "3-pair-again"; running "pair again"
xcrun simctl terminate "$UDID" "$BUNDLE"

# A silent push, as the Mac sends: the app is started in the background and stays up to answer.
cat > /tmp/wake.apns <<JSON
{"Simulator Target Bundle": "$BUNDLE", "aps": {"content-available": 1}}
JSON
xcrun simctl push "$UDID" "$BUNDLE" /tmp/wake.apns && sleep 3 && running "woken by a silent push" || echo "the simulator took no silent push"

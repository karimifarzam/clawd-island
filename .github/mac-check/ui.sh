#!/bin/bash
# Temporary: builds the iPhone app with a UI test, and taps its session cards in a simulator.
set -euo pipefail
OUT="$PWD/mac-check-out"
mkdir -p "$OUT"
cd ios
brew install xcodegen > /dev/null 2>&1 || brew install xcodegen
mkdir -p UITests
cp ../.github/mac-check/ui-tests/*.swift UITests/
cp ../.github/mac-check/check.yml check.yml
xcodegen generate --spec check.yml --quiet
xcodebuild -version

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = [d for runtime, ds in json.load(sys.stdin)["devices"].items() if "iOS" in runtime for d in ds]
pro = [d for d in devices if re.search(r"iPhone 1[5-9] Pro$", d["name"])]
print((pro or devices)[-1]["udid"])')
xcrun simctl list devices | grep "$UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b > /dev/null

set +e
TEST_RUNNER_CHECK_OUT="$OUT" xcodebuild -project ClawdIsland.xcodeproj -scheme ClawdIslandCheck \
    -destination "id=$UDID" -derivedDataPath build -resultBundlePath "$OUT/check.xcresult" \
    CODE_SIGNING_ALLOWED=NO test > "$OUT/xcodebuild.log" 2>&1
status=$?
set -e
echo "xcodebuild exited $status"
grep -E "error:|warning:.*(Sessions|SessionSummary|ClawdIslandApp|Pairing)\.swift" "$OUT/xcodebuild.log" | sort -u | head -40 || true
grep -E "Test (Case|Suite)|\*\* TEST" "$OUT/xcodebuild.log" | tail -10 || true

if [ -f "$OUT/results.txt" ]; then
    cat "$OUT/results.txt"
    while IFS= read -r line; do
        case "$line" in
            FAIL*) echo "::error::$line" ;;
            PASS*) echo "::notice::$line" ;;
        esac
    done < "$OUT/results.txt"
else
    echo "::error::The UI test wrote no results"
    tail -60 "$OUT/xcodebuild.log"
fi
xcrun xcresulttool export attachments --path "$OUT/check.xcresult" --output-path "$OUT/attachments" > /dev/null 2>&1 || true
# What the system logged about the link the card handed on.
xcrun simctl spawn "$UDID" log show --last 15m --style compact \
    --predicate 'eventMessage CONTAINS "SampleSession" OR eventMessage CONTAINS "claude.ai/code"' > "$OUT/link.log" 2>&1 || true
grep -c . "$OUT/link.log" || true
head -15 "$OUT/link.log" || true
exit $status

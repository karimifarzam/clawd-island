#!/bin/bash
set -uo pipefail
OUT="$PWD/mac-check-out"; mkdir -p "$OUT"
cp -R .github/mac-check/TapTests ios/TapTests
cd ios
brew install xcodegen > /dev/null 2>&1
python3 - <<'PY'
p = "project.yml"; s = open(p).read()
s = s.replace("\nschemes:\n", """
  TapTests:
    type: bundle.ui-testing
    platform: iOS
    sources: [TapTests]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.example.clawdisland.taptests
        GENERATE_INFOPLIST_FILE: YES
    dependencies:
      - target: ClawdIsland
schemes:
  TapTests:
    build:
      targets:
        ClawdIsland: all
        TapTests: [test]
    test:
      targets: [TapTests]
""", 1)
open(p, "w").write(s)
PY
xcodegen generate --quiet || exit 1
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = [d for runtime, ds in json.load(sys.stdin)["devices"].items() if "iOS" in runtime for d in ds]
print([d for d in devices if re.search(r"iPhone 1[5-9] Pro$", d["name"])][-1]["udid"])')
xcodebuild test -project ClawdIsland.xcodeproj -scheme TapTests -destination "id=$UDID" \
    -derivedDataPath build -resultBundlePath "$OUT/tap.xcresult" CODE_SIGN_IDENTITY=- > "$OUT/xcodebuild.log" 2>&1
status=$?
grep -E "error:|Test Case|Executed|TEST |ClawdLiveActivity.*warning" "$OUT/xcodebuild.log" | sort -u | head -60
xcrun xcresulttool export attachments --path "$OUT/tap.xcresult" --output-path "$OUT/shots" > /dev/null 2>&1
rm -rf "$OUT/tap.xcresult"
exit $status

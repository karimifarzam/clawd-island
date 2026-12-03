#!/bin/bash
# Prepares the iPhone app for building: checks the prerequisites and generates
# ClawdIsland.xcodeproj from project.yml. Run it again whenever project.yml changes.
set -euo pipefail
cd "$(dirname "$0")"

# xcrun exits 0 even when the licence hasn't been accepted, so read what it says.
if ! SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>&1) || [ ! -d "$SDK" ]; then
    echo "Xcode isn't ready. Install Xcode, then accept its licence:  sudo xcodebuild -license"
    exit 1
fi
if ! command -v xcodegen >/dev/null; then
    echo "XcodeGen is needed to create the project:  brew install xcodegen"
    exit 1
fi
if [ ! -f Config/Local.xcconfig ]; then
    cp Config/Local.xcconfig.example Config/Local.xcconfig
    echo "Created ios/Config/Local.xcconfig. Put your Team ID and a bundle identifier in it, then run this again."
    exit 1
fi

xcodegen generate --quiet
echo "Generated ios/ClawdIsland.xcodeproj"

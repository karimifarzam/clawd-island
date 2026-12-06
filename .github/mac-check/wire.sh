#!/bin/bash
# Temporary: checks the session list the Mac sends against the iPhone app's decoding of it.
set -euo pipefail
OUT="$PWD/mac-check-out"
mkdir -p "$OUT" /tmp/wire
SRC=$(ls Sources/*.swift | grep -v '/main.swift$')
swiftc -swift-version 5 -target arm64-apple-macos14.0 $SRC .github/mac-check/wire-mac/main.swift -o /tmp/wire/mac
/tmp/wire/mac "$OUT" | tee "$OUT/wire-mac.txt"
# The iPhone types, without ActivityKit (which macOS doesn't have).
sed 's/^import ActivityKit$//' ios/Shared/ClawdActivityAttributes.swift > /tmp/wire/Attributes.swift
printf 'protocol ActivityAttributes: Codable, Hashable { associatedtype ContentState: Codable & Hashable }\n' > /tmp/wire/Stub.swift
swiftc -swift-version 5 -target arm64-apple-macos14.0 /tmp/wire/Stub.swift /tmp/wire/Attributes.swift ios/Shared/SessionSummary.swift \
    .github/mac-check/wire-ios/main.swift -o /tmp/wire/ios
/tmp/wire/ios "$OUT" | tee "$OUT/wire-ios.txt"

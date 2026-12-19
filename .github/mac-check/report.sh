#!/bin/bash
# Seals reports as the iPhone app does (same source file), hands them to the running Mac app
# over its socket as the relay's helper does, and reads what the Mac made of them.
set -euo pipefail
OUT="$PWD/mac-check-out"; mkdir -p "$OUT"
D="$HOME/.claude/clawd-island"; mkdir -p "$D"
T=$(mktemp -d)

cat > "$T/main.swift" <<'SWIFT'
import Foundation
let a = CommandLine.arguments
switch a[1] {
case "secret": print(PhoneReport.newSecret())
case "inbox": print(PhoneReport.inbox(topic: a[2]))
case "seal":  // seal <secret> <token> <shown> <at>
    print(PhoneReport(token: a[3], wake: "bb22", shown: Int(a[4])!, at: Double(a[5])!).sealed(with: a[2])!)
case "open":
    print(PhoneReport.open(a[3], secret: a[2]).map { "\($0.token) \($0.wake ?? "-") \($0.shown) \($0.at)" } ?? "nil")
default: break
}
SWIFT
swiftc -O Sources/PhoneReport.swift "$T/main.swift" -o "$T/report"
R="$T/report"

fail() { echo "FAILED: $1"; exit 1; }
SECRET=$("$R" secret); OTHER=$("$R" secret)
[ "$("$R" open "$SECRET" "$("$R" seal "$SECRET" cc33 0 1000)")" = "cc33 bb22 0 1000.0" ] || fail "round trip"
[ "$("$R" open "$OTHER" "$("$R" seal "$SECRET" cc33 0 1000)")" = "nil" ] || fail "opened with the wrong secret"
[ "$("$R" inbox testtopic123)" = "$(printf 'clawd-phone:testtopic123' | shasum -a 256 | cut -d' ' -f1)" ] || fail "inbox differs from the Worker's"
echo "Sealing, opening and the inbox address agree."

# A pairing the Mac app can load. Switched off ("enabled": false), so it takes reports but
# sends nothing to Apple: the key and team here are made up.
openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt > "$D/AuthKey_TESTKEY123.p8"
cat > "$D/iphone.json" <<JSON
{"token":"aa11","bundle":"com.example.clawdisland","team":"ABCDE12345","environment":"development",
 "device":"Test iPhone","channel":"dGVzdA==","enabled":false,"version":3,"secret":"$SECRET","refused":true}
JSON
open "build/Clawd Island.app"; sleep 8
pgrep -x ClawdIsland > /dev/null && echo "The Mac app is running." || fail "the Mac app is not running"

hand() {  # as the relay's helper hands a phone note on
python3 - "$D/island.sock" "$1" <<'PY'
import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1])
s.sendall(b'#env {"entry":"cloud"}\n' + json.dumps({"hook_event_name": "_PhoneReport", "report": sys.argv[2]}).encode())
s.close()
PY
sleep 2
}
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2]))' "$D/iphone.json" "$1"; }

hand "$("$R" seal "$OTHER" dd44 0 2000)"
[ "$(field token)" = "aa11" ] || fail "took a report sealed with another secret"
hand "not a report"
[ "$(field token)" = "aa11" ] || fail "took rubbish"
hand "$("$R" seal "$SECRET" cc33 0 2000)"
[ "$(field token)" = "cc33" ] || fail "did not take the new code (token is $(field token))"
[ "$(field refused)" = "None" ] || fail "still marked refused"
[ "$(field wake)" = "bb22" ] || fail "did not keep the wake token"
hand "$("$R" seal "$SECRET" ee55 0 1500)"
[ "$(field token)" = "cc33" ] || fail "took an older report, played again"
hand "$("$R" seal "$SECRET" ff66 1 3000)"
[ "$(field token)" = "ff66" ] || fail "did not take a second new code"
echo "The Mac app takes a new code from a sealed, newer report, and nothing else."
echo "--- iphone.log"; cat "$D/iphone.log"
cp "$D/iphone.log" "$OUT/iphone.log"
grep -c "the iPhone sent a new pairing code" "$D/iphone.log" | grep -qx 2 || fail "expected two new codes in the log"

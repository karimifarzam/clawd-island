#!/bin/bash
# Launches the built app and checks the resting island: Clawd at first, the last agent used
# afterwards (also after a restart), nothing to the right while nothing is going on.
set -uo pipefail
OUT="$PWD/mac-check-out"
mkdir -p "$OUT"
APP="$PWD/build/Clawd Island.app"
HOOK="$APP/Contents/MacOS/clawd-hook"
FAILS=0

send() { local args="$1"; shift; printf '%s' "$1" | "$HOOK" $args > /dev/null; }
control() { printf '%s' "$1" | "$HOOK" > /dev/null; }
look() {
    sleep "${2:-1.5}"
    rm -f "$OUT/$1.json"
    control "{\"hook_event_name\":\"_Stats\",\"display\":\"all\",\"path\":\"$OUT/$1.json\"}"
    sleep 0.6
    echo "== $1: $(cat "$OUT/$1.json" 2>/dev/null || echo 'no stats')"
    screencapture -x "$OUT/$1.png"
}
expect() {  # name key value
    local got
    got=$(python3 -c 'import json,sys; v=json.load(open(sys.argv[1]))[sys.argv[2]]; print(str(v).lower())' "$OUT/$1.json" "$2" 2>/dev/null)
    if [ "$got" = "$3" ]; then echo "   ok: $2 = $3"; else echo "   FAIL: $2 = '$got', expected '$3'"; FAILS=$((FAILS + 1)); fi
}
launch() {
    open "$APP"
    for _ in $(seq 20); do pgrep -x ClawdIsland > /dev/null && break; sleep 0.5; done
    sleep 3
    pgrep -x ClawdIsland > /dev/null || { echo "The app is not running"; exit 1; }
}

python3 .github/mac-check/make-pet.py "$HOME/.codex/pets/testpet"
defaults delete local.clawd.island 2>/dev/null || true

launch
look 0-fresh 1
expect 0-fresh figure claude
expect 0-fresh present true
expect 0-fresh status false

control '{"hook_event_name":"_Pin","value":true,"display":"all"}'
look 1-fresh-opened 1.5
control '{"hook_event_name":"_Pin","value":false,"display":"all"}'

send codex '{"hook_event_name":"SessionStart","session_id":"cx","cwd":"/tmp/rocket"}'
look 2-codex-open-not-working
expect 2-codex-open-not-working figure claude
expect 2-codex-open-not-working status false

send codex '{"hook_event_name":"UserPromptSubmit","session_id":"cx","cwd":"/tmp/rocket"}'
send codex '{"hook_event_name":"PreToolUse","session_id":"cx","tool_name":"Bash","tool_input":{"command":"bash -lc '"'"'swift build'"'"'"}}'
look 3-codex-working
expect 3-codex-working figure codex
expect 3-codex-working status true

send codex '{"hook_event_name":"Stop","session_id":"cx"}'
look 4-codex-done 0.8
expect 4-codex-done status true

control '{"hook_event_name":"_Clear"}'
look 5-cleared 1.5
expect 5-cleared figure codex
expect 5-cleared present true
expect 5-cleared status false
echo "lastAgent saved: $(defaults read local.clawd.island lastAgent 2>&1)"

osascript -e 'quit app "Clawd Island"' 2>/dev/null || pkill -x ClawdIsland
sleep 2
pkill -x ClawdIsland 2>/dev/null; sleep 1
launch
look 6-after-restart 1
expect 6-after-restart figure codex
expect 6-after-restart status false

send "antigravity PreInvocation" '{"conversationId":"ag","workspacePaths":["/tmp/orbit"],"invocationNum":0}'
send "antigravity PreToolUse" '{"conversationId":"ag","workspacePaths":["/tmp/orbit"],"toolCall":{"id":"1","name":"run_command","args":{"CommandLine":"npm test","toolSummary":"Running the tests"}}}'
look 7-antigravity-working
expect 7-antigravity-working figure antigravity
expect 7-antigravity-working status true
send "antigravity Stop" '{"conversationId":"ag","terminationReason":"USER_CANCELED"}'
look 8-antigravity-stopped
expect 8-antigravity-stopped figure antigravity
expect 8-antigravity-stopped status false

send "" '{"hook_event_name":"UserPromptSubmit","session_id":"cl","cwd":"/tmp/clawd-island"}'
send "" '{"hook_event_name":"PreToolUse","session_id":"cl","tool_name":"Edit","tool_input":{"file_path":"/tmp/Views.swift"}}'
look 9-claude-working
expect 9-claude-working figure claude
expect 9-claude-working status true
send "" '{"hook_event_name":"SessionEnd","session_id":"cl"}'
control '{"hook_event_name":"_Clear"}'
look 10-claude-cleared 1.5
expect 10-claude-cleared figure claude
expect 10-claude-cleared status false

# A click with nothing going on: no Claude app here, so claude.ai/code opens in the browser.
control '{"hook_event_name":"_Open"}'
sleep 4
echo "Browser after _Open: $(pgrep -lx Safari || echo none)"
screencapture -x "$OUT/11-after-open.png"

# Crops of the top-right corner, where the pill sits on a display without an island.
for f in "$OUT"/*.png; do
    w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/ {print $2}')
    sips --cropToHeightWidth 120 900 --cropOffset 0 $((w - 900)) "$f" --out "${f%.png}-corner.png" > /dev/null 2>&1 || true
done
pgrep -x ClawdIsland > /dev/null && echo "Still running at the end." || echo "The app quit or crashed."
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i clawd || true
echo "Failures: $FAILS"
exit $FAILS

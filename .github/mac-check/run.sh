#!/bin/bash
# Launches the built app, plays pretend Claude Code, Codex and Antigravity sessions into it,
# and records what the island says it shows (its _Stats report) plus screenshots.
set -uo pipefail
OUT="$PWD/mac-check-out"
mkdir -p "$OUT"
APP="$PWD/build/Clawd Island.app"
HOOK="$APP/Contents/MacOS/clawd-hook"

send() { local args="$1"; shift; printf '%s' "$1" | "$HOOK" $args > /dev/null; }
control() { printf '%s' "$1" | "$HOOK" > /dev/null; }
look() {
    sleep "${2:-1.5}"
    control "{\"hook_event_name\":\"_Stats\",\"display\":\"all\",\"path\":\"$OUT/$1.json\"}"
    sleep 0.6
    echo "== $1: $(cat "$OUT/$1.json" 2>/dev/null || echo 'no stats')"
    screencapture -x "$OUT/$1.png"
}

python3 .github/mac-check/make-pet.py "$HOME/.codex/pets/testpet"
system_profiler SPDisplaysDataType | grep -iE "resolution|display type" || true

open "$APP"
sleep 4
pgrep -x ClawdIsland > /dev/null || { echo "The app is not running"; exit 1; }
echo "App is running."

look 0-empty 1

send codex '{"hook_event_name":"SessionStart","session_id":"cx","cwd":"/tmp/rocket"}'
look 1-codex-asleep

send codex '{"hook_event_name":"UserPromptSubmit","session_id":"cx","cwd":"/tmp/rocket"}'
send codex '{"hook_event_name":"PreToolUse","session_id":"cx","tool_name":"update_plan","tool_input":{"plan":[{"step":"Read the code","status":"completed"},{"step":"Fix the bug","status":"in_progress"},{"step":"Run the tests","status":"pending"}]}}'
send codex '{"hook_event_name":"PreToolUse","session_id":"cx","tool_name":"Bash","tool_input":{"command":"bash -lc '"'"'swift build'"'"'"}}'
look 2-codex-working

send codex '{"hook_event_name":"PermissionRequest","session_id":"cx","tool_name":"Bash","tool_input":{"command":"rm -rf build","description":"Delete the build folder"}}'
look 3-codex-needs-you

send "antigravity PreInvocation" '{"conversationId":"ag","workspacePaths":["/tmp/orbit"],"invocationNum":0}'
send "antigravity PreToolUse" '{"conversationId":"ag","workspacePaths":["/tmp/orbit"],"toolCall":{"id":"1","name":"run_command","args":{"CommandLine":"npm test","toolSummary":"Running the tests"}}}'
send codex '{"hook_event_name":"PostToolUse","session_id":"cx","tool_name":"Bash","tool_input":{}}'
control '{"hook_event_name":"_Follow","session":"ag"}'
look 4-antigravity-working

control '{"hook_event_name":"_Follow"}'
send "" '{"hook_event_name":"UserPromptSubmit","session_id":"cl","cwd":"/tmp/clawd-island"}'
send "" '{"hook_event_name":"PreToolUse","session_id":"cl","tool_name":"Edit","tool_input":{"file_path":"/tmp/Views.swift"}}'
control '{"hook_event_name":"_Follow","session":"cl"}'
look 5-claude-working

control '{"hook_event_name":"_Follow"}'
control '{"hook_event_name":"_Pin","value":true,"display":"all"}'
look 6-opened-panel 2

control '{"hook_event_name":"_Pin","value":false,"display":"all"}'
send codex '{"hook_event_name":"Stop","session_id":"cx"}'
control '{"hook_event_name":"_Follow","session":"cx"}'
look 7-codex-done 0.8

send "antigravity Stop" '{"conversationId":"ag","terminationReason":"NO_TOOL_CALL","continuationActive":false}'
control '{"hook_event_name":"_Follow","session":"ag"}'
look 8-antigravity-done 0.8

control '{"hook_event_name":"_Clear"}'
look 9-cleared-again 1.5

# Crops of the top-right corner, where the pill sits on a display without an island.
for f in "$OUT"/*.png; do
    w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/ {print $2}')
    sips --cropToHeightWidth 120 900 --cropOffset 0 $((w - 900)) "$f" --out "${f%.png}-corner.png" > /dev/null 2>&1 || true
done
pgrep -x ClawdIsland > /dev/null && echo "Still running at the end." || echo "The app quit or crashed."
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i clawd || true

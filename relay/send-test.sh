#!/bin/bash
# Sends a pretend cloud session ("Relay self-test") through your Cloudflare relay to Clawd Island,
# keeps it there for 45 seconds, then ends it. Watch the island while it runs.
set -e
R=~/.claude/clawd-relay
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
awk "/<<'CLAWD_RELAY'/{f=1;next}/^CLAWD_RELAY\$/{f=0}f" "$R/cloud-setup.sh" > "$T/hook.py"
hook() { printf '%s' "$1" | env -i PATH=/usr/bin:/bin HOME="$T" /usr/bin/python3 -I "$T/hook.py"; }
S="selftest-$(date +%s)"; C='"cwd":"/home/user/relay-self-test"'
hook '{"session_id":"'$S'","hook_event_name":"SessionStart",'$C'}'
hook '{"session_id":"'$S'","hook_event_name":"UserPromptSubmit",'$C'}'
hook '{"session_id":"'$S'","hook_event_name":"PreToolUse",'$C',"tool_name":"TodoWrite","tool_input":{"todos":[{"content":"Relay self-test","status":"in_progress"},{"content":"Show up on Clawd Island","status":"pending"}]}}'
echo "Sent. Look at Clawd Island now; the test session ends in 45 seconds."
sleep 45
hook '{"session_id":"'$S'","hook_event_name":"SessionEnd",'$C'}'
echo "Test session ended."

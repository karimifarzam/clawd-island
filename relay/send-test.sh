#!/bin/bash
# Sends a pretend cloud session ("Relay self-test") through your Cloudflare relay to Clawd Island,
# keeps it there for 45 seconds, then ends it. Watch the island while it runs.
#
#   ./send-test.sh               as a Claude Code cloud session
#   ./send-test.sh codex         as a Codex session on another machine
#   ./send-test.sh antigravity   as an Antigravity conversation on another machine
set -e
AGENT=${1:-claude}
R=~/.claude/clawd-relay
case "$AGENT" in
    claude) SCRIPT=cloud-setup.sh ;;
    codex) SCRIPT=codex-remote-setup.sh ;;
    antigravity) SCRIPT=antigravity-remote-setup.sh ;;
    *) echo "usage: $0 [claude|codex|antigravity]" >&2; exit 1 ;;
esac
[ -f "$R/$SCRIPT" ] || "$(dirname "$0")/cloud-scripts.sh" >/dev/null
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
awk "/<<'CLAWD_RELAY'/{f=1;next}/^CLAWD_RELAY\$/{f=0}f" "$R/$SCRIPT" > "$T/hook.py"
hook() { printf '%s' "$2" | env -i PATH=/usr/bin:/bin HOME="$T" /usr/bin/python3 -I "$T/hook.py" $1 >/dev/null; sleep 1; }
S="selftest-$(date +%s)"; C='"cwd":"/home/user/relay-self-test"'
case "$AGENT" in
    claude)
        hook "" '{"session_id":"'$S'","hook_event_name":"SessionStart",'$C'}'
        hook "" '{"session_id":"'$S'","hook_event_name":"UserPromptSubmit",'$C'}'
        hook "" '{"session_id":"'$S'","hook_event_name":"PreToolUse",'$C',"tool_name":"TodoWrite","tool_input":{"todos":[{"content":"Relay self-test","status":"in_progress"},{"content":"Show up on Clawd Island","status":"pending"}]}}'
        ;;
    codex)
        hook codex '{"session_id":"'$S'","hook_event_name":"SessionStart",'$C',"source":"startup"}'
        hook codex '{"session_id":"'$S'","hook_event_name":"UserPromptSubmit",'$C',"prompt":"(not sent)"}'
        hook codex '{"session_id":"'$S'","hook_event_name":"PreToolUse",'$C',"tool_name":"update_plan","tool_input":{"plan":[{"step":"Relay self-test","status":"in_progress"},{"step":"Show up on Clawd Island","status":"pending"}]}}'
        ;;
    antigravity)
        A='"conversationId":"'$S'","workspacePaths":["/home/antigravity/relay-self-test"]'
        hook "antigravity SessionStart" '{'$A'}'
        hook "antigravity PreInvocation" '{'$A',"invocationNum":0}'
        hook "antigravity PreToolUse" '{'$A',"toolCall":{"name":"run_command","args":{"CommandLine":"echo relay self-test","toolSummary":"Testing the relay"}}}'
        ;;
esac
echo "Sent. Look at Clawd Island now; the test session ends in 45 seconds."
sleep 45
case "$AGENT" in
    claude) hook "" '{"session_id":"'$S'","hook_event_name":"SessionEnd",'$C'}' ;;
    codex) hook codex '{"session_id":"'$S'","hook_event_name":"SessionEnd",'$C',"reason":"other"}' ;;
    antigravity) hook "antigravity Stop" '{'$A',"terminationReason":"USER_CANCELED"}' ;;
esac
echo "Test session ended."

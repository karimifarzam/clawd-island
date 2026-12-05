#!/bin/bash
# Sets up your own Cloudflare relay, so Claude Code sessions in Claude's cloud show up on
# Clawd Island too. Safe to run again: it keeps the relay's address and key, and redeploys.
set -euo pipefail
cd "$(dirname "$0")"

DIR="$HOME/.claude/clawd-relay"
LABEL=local.clawd.relay
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

NODE=$(command -v node || true)
if [ -z "$NODE" ] || ! "$NODE" -e 'process.exit(typeof WebSocket === "function" ? 0 : 1)'; then
  echo "The relay needs Node 22 or later (brew install node)." >&2
  exit 1
fi

npm install --no-audit --no-fund --silent
if npx wrangler whoami 2>&1 | grep -q "not authenticated"; then
  npx wrangler login
fi

# 1. The Worker. On an account with no workers.dev subdomain yet, Wrangler registers one.
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
npx wrangler deploy 2>&1 | tee "$LOG"
URL=$(grep -oE 'https://clawd-relay\.[A-Za-z0-9-]+\.workers\.dev' "$LOG" | head -1 || true)
if [ -z "$URL" ]; then
  echo "Couldn't find the relay's address in Wrangler's output above." >&2
  exit 1
fi

# 2. The relay's secret address and the key that seals each event. Made once, kept after.
umask 077
mkdir -p "$DIR"
python3 - "$DIR/config.json" "$URL" <<'PY'
import json, secrets, sys
path, url = sys.argv[1], sys.argv[2]
try:
    with open(path) as f:
        config = json.load(f)
except (OSError, ValueError):
    config = {"topic": secrets.token_urlsafe(32), "key": secrets.token_urlsafe(30)}
config["url"] = url
with open(path, "w") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
PY
python3 -c 'import json, sys; sys.stdout.write(json.load(open(sys.argv[1]))["topic"])' "$DIR/config.json" \
  | npx wrangler secret put RELAY_TOPIC

# 3. The helper on this Mac that hands relayed events to the island. Starts at login.
cp mac/listener.mjs "$DIR/listener.mjs"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <!-- Brings Claude Code cloud sessions from your Cloudflare relay to Clawd Island. -->
    <key>ProgramArguments</key>
    <array>
        <string>$NODE</string>
        <string>$DIR/listener.mjs</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>10</integer>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$DIR/listener.log</string>
    <key>StandardErrorPath</key><string>$DIR/listener.log</string>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

# 4. The setup script for your cloud environment, with this relay's address and key filled in.
python3 - "$DIR/config.json" cloud/cloud-setup.template.sh "$DIR/cloud-setup.sh" <<'PY'
import json, sys
config = json.load(open(sys.argv[1]))
text = open(sys.argv[2]).read()
for name, value in (("__URL__", config["url"]), ("__TOPIC__", config["topic"]),
                    ("__KEY__", config["key"]), ("__HOST__", config["url"].split("://", 1)[1])):
    text = text.replace(name, value)
with open(sys.argv[3], "w") as f:
    f.write(text)
PY

cat <<DONE

Relay ready at $URL, and the helper is running (log: $DIR/listener.log).

To connect a cloud environment:
  1. On this Mac, copy its setup script:   pbcopy < ~/.claude/clawd-relay/cloud-setup.sh
  2. In Claude, edit the cloud environment and paste it into Setup script.
  3. Under Network access, choose Limited and add ${URL#https://} to Allowed domains.
  4. Save, then start a new cloud session.

To check the island without a cloud session:  ./send-test.sh
DONE

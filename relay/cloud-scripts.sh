#!/bin/bash
# Writes the cloud-side setup scripts, with your relay's address and key filled in, to
# ~/.claude/clawd-relay/. setup.sh runs this; run it on its own to bring the scripts up to date
# after pulling changes, without redeploying anything.
#
#   cloud-setup.sh                 Claude Code cloud environments
#   codex-remote-setup.sh          Codex on another machine of yours (not Codex cloud tasks)
#   antigravity-remote-setup.sh    Antigravity on another machine of yours (not Remote Agents)
#
# Each holds the relay's address and key, so keep them private.
set -euo pipefail
cd "$(dirname "$0")"

DIR="$HOME/.claude/clawd-relay"
if [ ! -f "$DIR/config.json" ]; then
    echo "No relay yet. Run ./relay/setup.sh first." >&2
    exit 1
fi

umask 077
python3 - "$DIR" <<'PY'
import json, os, sys
folder = sys.argv[1]
config = json.load(open(os.path.join(folder, "config.json")))
values = {"__URL__": config["url"], "__TOPIC__": config["topic"], "__KEY__": config["key"],
          "__HOST__": config["url"].split("://", 1)[1]}
hook = open("cloud/clawd-relay.py").read().rstrip("\n")
for template, name in (("cloud-setup.template.sh", "cloud-setup.sh"),
                       ("codex-remote-setup.template.sh", "codex-remote-setup.sh"),
                       ("antigravity-remote-setup.template.sh", "antigravity-remote-setup.sh")):
    text = open(os.path.join("cloud", template)).read().replace("__HOOK__", hook)
    for placeholder, value in values.items():
        text = text.replace(placeholder, value)
    with open(os.path.join(folder, name), "w") as f:
        f.write(text)
# An earlier version wrote a script for Codex cloud tasks, which turned out not to run hooks.
try:
    os.remove(os.path.join(folder, "codex-cloud-setup.sh"))
except OSError:
    pass
PY
echo "Wrote cloud-setup.sh, codex-remote-setup.sh and antigravity-remote-setup.sh in $DIR"

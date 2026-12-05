# Cloud sessions on Clawd Island

Claude Code sessions that run in Claude's cloud can't reach the island's socket on your Mac. This folder sets up a small relay of your own on Cloudflare that carries their progress to it.

```
cloud session ──hook──▶ your Cloudflare Worker ──WebSocket──▶ helper on your Mac ──socket──▶ Clawd Island
```

- **Cloud side:** a Claude Code hook, installed by your cloud environment's setup script, sends a short summary of each event to the Worker.
- **Relay:** a Cloudflare Worker with one Durable Object. It passes each summary straight on to whoever is listening, and keeps the ones that matter for two hours so a Mac that was asleep catches up.
- **Mac side:** a helper (a launch agent running Node) holds a WebSocket open to the Worker and hands each event to the island, exactly as the island's own hook does for local sessions.

## Privacy

- Each summary is encrypted in the cloud with a key that only your Mac holds (AES-256, the same `openssl enc` envelope the Mac opens with Node's crypto). Cloudflare sees scrambled text.
- The Worker answers only at a long random address; anything else gets a 404.
- A summary holds the session's title, working folder, plan or todo items, notification text (such as a permission request), and the first 100 characters of a tool call's command, file path or description. Your prompts and tool output are never sent.

## Cost

Nothing, on Cloudflare's free plan. It allows 100,000 requests a day; a busy day of cloud sessions uses a few thousand. If the limit were ever reached, requests fail until midnight UTC; the free plan never bills.

## Set up

You need a Cloudflare account (free) and Node 22 or later on the Mac.

```bash
./relay/setup.sh
```

It signs you in to Cloudflare if needed, deploys the Worker, makes the relay's secret address and key (kept in `~/.claude/clawd-relay/`), starts the helper, and writes your cloud environment's setup script to `~/.claude/clawd-relay/cloud-setup.sh`. Then:

1. On your Mac, copy that script: `pbcopy < ~/.claude/clawd-relay/cloud-setup.sh`
2. In Claude, edit your cloud environment and paste it into **Setup script**. Paste the script itself, not the command.
3. Under **Network access**, choose **Limited** and add the relay's host (`setup.sh` prints it, e.g. `clawd-relay.<your-subdomain>.workers.dev`) to **Allowed domains**.
4. Save, then start a new cloud session. Sessions already running are not affected.

The setup script holds the relay's address and key, so keep it private. Running `setup.sh` again keeps both and redeploys.

To see a pretend cloud session reach the island (it ends itself after 45 seconds):

```bash
./relay/send-test.sh
```

## Good to know

- A cloud session shows on the island under its own title. Click it to open it in the Claude desktop app (`claude://code/<id>`), or on claude.ai if the desktop app isn't installed.
- If your Cloudflare account has no `workers.dev` subdomain yet, Wrangler registers one for the whole account during the first deploy. You can rename it in the dashboard; run `setup.sh` again afterwards and paste the new cloud script.
- Events that need you, plan changes, and session start and end always go through. Ordinary tool calls go at most every 3 seconds per session.
- Cloudflare turns away Python's default client name (error 1010), so the cloud hook sends its own.

## Remove

```bash
launchctl bootout "gui/$(id -u)/local.clawd.relay"
rm ~/Library/LaunchAgents/local.clawd.relay.plist
rm -rf ~/.claude/clawd-relay
(cd relay && npx wrangler delete)
```

Then take the setup script out of your cloud environment.

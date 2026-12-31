# Cloud sessions on Clawd Island

Sessions that run somewhere else can't reach the island's socket on your Mac. This folder sets up a small relay of your own on Cloudflare that carries their progress to it:

- **Claude Code sessions in Claude's cloud.**
- **Codex or Antigravity on another machine of yours**, such as a server you work on over SSH.

It can't carry **Antigravity's Remote Agents**, and **Codex cloud tasks** don't need it; see [What can't be shown](#what-cant-be-shown).

The relay also carries one thing the other way for the iPhone app, if you use it: the phone's new pairing code, after iOS has replaced it (usually when the phone restarts), so you don't have to pair again by hand. See [After a restart of the iPhone](../README.md#after-a-restart-of-the-iphone).

```
cloud session ──hook──▶ your Cloudflare Worker ──WebSocket──▶ helper on your Mac ──socket──▶ Clawd Island
```

- **Cloud side:** a hook in the cloud machine (`cloud/clawd-relay.py`, the same for all three agents) sends a short summary of each event to the Worker. A setup script installs it. It answers the agent at once and sends from the background, so it never slows a session down.
- **Relay:** a Cloudflare Worker with one Durable Object. It passes each summary straight on to whoever is listening, and keeps the ones that matter for two hours so a Mac that was asleep catches up.
- **Mac side:** a helper (a launch agent running Node) holds a WebSocket open to the Worker and hands each event to the island, exactly as the island's own hook does for local sessions.

## Privacy

- Each summary is encrypted in the cloud with a key that only your Mac holds (AES-256, the same `openssl enc` envelope the Mac opens with Node's crypto). Cloudflare sees scrambled text.
- The Worker answers only at a long random address; anything else gets a 404.
- The iPhone app posts to a second address, made from the first (a SHA-256 of it) so that it doesn't give the first away. It only takes notes in: nothing can be listened to there. Each note is sealed with a secret the phone and the Mac share from pairing, and holds the phone's push tokens and how many of the Mac's activities it shows.
- A summary holds the session's title (Claude Code only), working folder, plan or todo items, notification text (such as a permission request), and the first 100 characters of a tool call's command, file path or description. For a Codex patch, only the names of the files it touches. Your prompts and tool output are never sent.

## Cost

Nothing, on Cloudflare's free plan. It allows 100,000 requests a day; a busy day of cloud sessions uses a few thousand. If the limit were ever reached, requests fail until midnight UTC; the free plan never bills.

## Set up

You need a Cloudflare account (free) and Node 22 or later on the Mac.

```bash
./relay/setup.sh
```

It signs you in to Cloudflare if needed, deploys the Worker, makes the relay's secret address and key (kept in `~/.claude/clawd-relay/`), starts the helper, and writes a setup script for each kind of cloud to `~/.claude/clawd-relay/`. If you set the relay up before Codex and Antigravity were supported, write the new scripts without redeploying anything:

```bash
./relay/cloud-scripts.sh
```

### Claude Code cloud sessions

1. On your Mac, copy that script: `pbcopy < ~/.claude/clawd-relay/cloud-setup.sh`
2. In Claude, edit your cloud environment and paste it into **Setup script**. Paste the script itself, not the command.
3. Under **Network access**, choose **Limited** and add the relay's host (`setup.sh` prints it, e.g. `clawd-relay.<your-subdomain>.workers.dev`) to **Allowed domains**.
4. Save, then start a new cloud session. Sessions already running are not affected.

### Codex on another machine

On a machine where you run Codex yourself (the CLI on a server, say):

1. On your Mac, copy the script: `pbcopy < ~/.claude/clawd-relay/codex-remote-setup.sh`
2. Paste it into a terminal on that machine and press Return. It adds the hooks to `~/.codex/hooks.json` there, then tries the relay and says whether it got through.
3. In Codex on that machine, run `/hooks` and trust the Clawd Island hooks.

### Antigravity on another machine

On a machine you reach from the Antigravity app with **SSH Host**, or where you run the Antigravity CLI:

1. On your Mac, copy the script: `pbcopy < ~/.claude/clawd-relay/antigravity-remote-setup.sh`
2. Paste it into a terminal on that machine and press Return. It adds the hooks to `~/.gemini/config/hooks.json` there, then tries the relay: if it gets through, it says so and Gemini's sparkle shows on your Mac's island for a few seconds.
3. Start a new conversation on that machine.

Before each tool call the hook answers "allow", which hands the call on to Antigravity's own permission rules, as if there were no hook.

Neither of these two has been tried on a second machine. The hook itself has been run from a Linux machine through the relay to the island, and both agents run the same kind of hook on this Mac.

### Keep the scripts private

Each script holds the relay's address and key. Running `setup.sh` again keeps both and redeploys.

The hook can also be asked directly, on any machine it is installed on, whether it can reach the relay and whether your Mac is listening: `python3 ~/.gemini/clawd-relay.py check antigravity` (or `~/.codex/clawd-relay.py check codex`, `~/.claude/clawd-relay.py check claude`).

To see a pretend cloud session reach the island (it ends itself after 45 seconds):

```bash
./relay/send-test.sh              # as a Claude Code cloud session
./relay/send-test.sh codex        # as a Codex session elsewhere, with your pet
./relay/send-test.sh antigravity  # as an Antigravity conversation elsewhere
```

## Good to know

- A Claude Code cloud session shows on the island under its own title. Click it to open it in the Claude desktop app (`claude://code/<id>`), or on claude.ai if the desktop app isn't installed.
- A Codex or Antigravity session on another machine shows under its working folder, with that agent's figure. A click brings up the Codex or Antigravity app on your Mac.
- Antigravity reports every call to its model; the hook sends only the first of each turn, so its tool calls aren't crowded out.
- If your Cloudflare account has no `workers.dev` subdomain yet, Wrangler registers one for the whole account during the first deploy. You can rename it in the dashboard; run `setup.sh` again afterwards and paste the new cloud script.
- Events that need you, plan changes, and session start and end always go through. Ordinary tool calls go at most every 3 seconds per session.
- Cloudflare turns away Python's default client name (error 1010), so the cloud hook sends its own.

## What can't be shown

- **Codex cloud tasks** (chats started with **Work in › Cloud**, and Work on your Mac) can't be shown through the relay. They are run from OpenAI's side, and OpenAI's documentation says that side runs no command hooks and none from your own configuration; it offers hooks there only to managed workspaces, through an admin's MCP service. Nothing in the cloud machine gets to report.
- **Antigravity's Remote Agents** (conversations started with **Remote**). The agent runs on Google's side and only sends its commands to the cloud machine. A `hooks.json` there is never read: tried with a hook that only logs the time, in `~/.gemini/config` and in `.agents`, over two turns of a remote conversation. Each conversation also gets a fresh machine, so nothing installed in one is there for the next.

The Codex app does log on your Mac when one of its cloud tasks starts, needs you and ends, and the island follows that log, without the relay. Antigravity notes down nothing.

## Remove

```bash
launchctl bootout "gui/$(id -u)/local.clawd.relay"
rm ~/Library/LaunchAgents/local.clawd.relay.plist
rm -rf ~/.claude/clawd-relay
(cd relay && npx wrangler delete)
```

Then take the setup script out of your Claude cloud environment. On another machine where you ran one of the other scripts, remove the `clawd-relay` entries from `~/.codex/hooks.json` or the `clawd-island-relay` entry from `~/.gemini/config/hooks.json`, and delete the `clawd-relay.py` next to them.

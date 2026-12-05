# Cloud sessions on Clawd Island

Sessions that run in someone's cloud can't reach the island's socket on your Mac: Claude Code's cloud sessions, Codex cloud tasks, and Antigravity's Remote Agents. This folder sets up a small relay of your own on Cloudflare that carries their progress to it.

```
cloud session ──hook──▶ your Cloudflare Worker ──WebSocket──▶ helper on your Mac ──socket──▶ Clawd Island
```

- **Cloud side:** a hook in the cloud machine (`cloud/clawd-relay.py`, the same for all three agents) sends a short summary of each event to the Worker. A setup script installs it. It answers the agent at once and sends from the background, so it never slows a session down.
- **Relay:** a Cloudflare Worker with one Durable Object. It passes each summary straight on to whoever is listening, and keeps the ones that matter for two hours so a Mac that was asleep catches up.
- **Mac side:** a helper (a launch agent running Node) holds a WebSocket open to the Worker and hands each event to the island, exactly as the island's own hook does for local sessions.

## Privacy

- Each summary is encrypted in the cloud with a key that only your Mac holds (AES-256, the same `openssl enc` envelope the Mac opens with Node's crypto). Cloudflare sees scrambled text.
- The Worker answers only at a long random address; anything else gets a 404.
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

### Codex cloud tasks

1. On your Mac, copy the script: `pbcopy < ~/.claude/clawd-relay/codex-cloud-setup.sh`
2. In Codex, open **Settings › Codex Cloud › Environments**, choose **Edit** from the environment's **…** menu, and paste it into the setup script.
3. Turn **agent internet access** on. Add the relay's host to the domain allowlist (or keep a preset and add it), and don't restrict HTTP methods to GET, HEAD and OPTIONS: the hook sends with POST, while the agent works.
4. Save, then start a new cloud task.

The script puts the hook in Codex's system hooks file, `/etc/codex/hooks.json`. Codex treats hooks there as set up by whoever runs the machine, here you, through the script you pasted, so it runs them without the `/hooks` review it asks for on your own computer.

### Antigravity Remote Agents

Remote conversations keep `~/.gemini` from one conversation to the next, so the hook needs installing only once:

1. On your Mac, copy the script: `pbcopy < ~/.claude/clawd-relay/antigravity-remote-setup.sh`
2. In Antigravity, open any remote conversation, open **Terminal** from its **Overview** panel, paste the script and press Return. It says that the hooks were added, then tries the relay from that machine: if it gets through, it says so and Gemini's sparkle shows on your Mac's island for a few seconds. If it can't, it says why.
3. Start a new remote conversation.

You can also save the script as a remote project's setup script (**Project Settings › Environment › Setup script**), which installs the hook in every new conversation of that project. Before each tool call the hook answers "allow", which hands the call on to Antigravity's own permission rules, as if there were no hook.

### Keep the scripts private

Each script holds the relay's address and key. Running `setup.sh` again keeps both and redeploys.

The hook can also be asked directly, on any cloud machine it is installed on, whether it can reach the relay and whether your Mac is listening: `python3 ~/.gemini/clawd-relay.py check antigravity` (or `~/.codex/clawd-relay.py check codex`, `~/.claude/clawd-relay.py check claude`).

To see a pretend cloud session reach the island (it ends itself after 45 seconds):

```bash
./relay/send-test.sh              # as a Claude Code cloud session
./relay/send-test.sh codex        # as a Codex cloud task, with your pet
./relay/send-test.sh antigravity  # as an Antigravity remote conversation
```

## Good to know

- A Claude Code cloud session shows on the island under its own title. Click it to open it in the Claude desktop app (`claude://code/<id>`), or on claude.ai if the desktop app isn't installed.
- A Codex cloud task or an Antigravity remote conversation shows under its working folder, with that agent's figure. A click brings up the Codex or Antigravity app, where it is listed.
- Antigravity reports every call to its model; the hook sends only the first of each turn, so its tool calls aren't crowded out.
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

Then take the setup script out of your cloud environments. In an Antigravity remote conversation, also remove the `clawd-island-relay` entry from `~/.gemini/config/hooks.json` and delete `~/.gemini/clawd-relay.py`.

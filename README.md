# Clawd Island

A little pixel Claude that lives in your MacBook's Dynamic Island and shows what Claude Code is doing.

![Clawd inside the empty island, and stepping aside for a system activity](docs/island.png)

*Left: asleep inside the empty island. Right: stepped aside while macOS shows its own audio activity.*

![Asleep, thinking, on step 2 of 3, waiting for you](docs/states.png)

*Asleep · thinking · on step 2 of 3 · waiting for you*

## What it does

- **Sleeps** in the island while no Claude Code session is running.
- **Marches** while Claude works, next to a dot spinner — or, when Claude has a plan or todo list, a progress ring with the step count.
- **Waves** beside an amber "!" when Claude needs your permission or has a question.
- **Jumps** beside a green check when a turn finishes, with how long it took.
- **Opens itself** for a few seconds when there is news: a new step, a permission request, a finished turn.
- **Hover** it for the current activity, the full step list and your other live sessions. **Click** to keep it open. **Right-click** for the menu (including Quit).
- **Shares the island.** When the island is empty, Clawd is inside it. When macOS shows something of its own there (Now Playing, a timer), he moves to a bubble just beside it and comes back afterwards.

## Requirements

- A MacBook with a Dynamic Island. Built and tested on one machine: a 16-inch PROLED MacBook Pro on macOS 27.2. See [Other Macs](#other-macs).
- [Claude Code](https://claude.com/claude-code), in the desktop app or the terminal.
- Apple's Command Line Tools (`xcode-select --install`), with the macOS 15 SDK or later. Xcode itself is not needed.

## Install

```bash
git clone https://github.com/karimifarzam/clawd-island.git
cd clawd-island
./install.sh
```

`install.sh` does four things:

1. Builds the app (`build.sh`). Because it is built on your own Mac, there is no Gatekeeper warning.
2. Copies it to `~/Applications/Clawd Island.app`.
3. Adds a login item (`~/Library/LaunchAgents/local.clawd.island.plist`) and starts it.
4. Adds hooks to `~/.claude/settings.json` so Claude Code reports to the island. Your original file is kept as `settings.json.before-clawd-island`.

Run it again after pulling changes.

## Uninstall

```bash
./uninstall.sh
```

A copy ships inside the app, so this works without the repository too:

```bash
~/Applications/Clawd\ Island.app/Contents/Resources/uninstall.sh
```

It removes the login item, the app, the hooks and `~/.claude/clawd-island`.

## How it works

**Progress comes from Claude Code hooks.** Eight hook events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `PreCompact`, `SessionEnd`) run `clawd-hook`, a small C program that forwards the event's JSON to the app over a Unix socket at `~/.claude/clawd-island/island.sock`. It prints nothing and always exits 0, so it cannot change what Claude does; it takes about 2 ms, and returns at once if the island isn't running. Step counts are read from the plan and todo tool calls Claude makes.

**Nothing leaves your Mac.** There is no network code, and the app needs no permissions — no Accessibility, no Screen Recording.

**Sharing the island.** macOS draws its own Live Activities in a pill that grows out from the camera, and offers no API for how wide that pill currently is. But the window server will say which window would take a click at any point (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`), and the system's island takes clicks exactly where its pill is. Clawd Island probes along the band four times a second to find the pill's real edges, and sits one window level below it so the system's content always draws on top.

**Animation is free.** Clawd's poses are discrete Core Animation keyframes played by the window server, so the app idles at roughly 0% CPU and about 18 MB while he marches.

The source is about 1,600 lines of Swift in [`Sources/`](Sources), plus the forwarder in [`hook/`](hook).

## Tuning

If the pill doesn't line up with your island, nudge it and restart the app:

```bash
defaults write local.clawd.island topInset 8
defaults write local.clawd.island pillHeight 40
```

## Other Macs

Untested — reports and fixes welcome.

- **Notch MacBooks:** the app reads the cutout from the same screen APIs, so Clawd and his status should appear either side of the notch, but the pill's shape was designed for the island.
- **No notch or island** (external display, lid closed): a small pill at the top centre of the screen.

## Limits

- Only Claude Code sessions show up. Chats in the Claude app or on claude.ai do not send hook events.
- A turn you interrupt sends no `Stop` event, so Clawd keeps working until the session goes quiet (10 minutes while thinking, 45 during a tool call) or you send another message.
- This is an overlay window, not a real Live Activity: the macOS 27.2 SDK does not offer ActivityKit to Mac apps.

## Not affiliated with Anthropic

This is an unofficial, personal project. It is not made, endorsed or supported by Anthropic. "Claude" and "Claude Code" are trademarks of Anthropic.

## License

[MIT](LICENSE) — use it as you please.

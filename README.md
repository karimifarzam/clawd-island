# Clawd Island

A little pixel Claude that lives in your MacBook's Dynamic Island and shows what Claude Code is doing.

![Clawd inside the empty island, and stepping aside for a system activity](docs/island.png)

*Left: asleep inside the empty island. Right: stepped aside while macOS shows its own audio activity.*

![Asleep, thinking, on step 2 of 3, waiting for you](docs/states.png)

*Asleep · thinking · on step 2 of 3 · waiting for you*

![Clawd in a Studio Display's menu bar, introducing a session by name](docs/menu-bar.png)

*On a Studio Display, in the menu bar, as it turns to the session "Fix flaky tests".*

![The island introducing the next session by name, then showing its progress](docs/switching.png)

*Taking turns: the island introduces the next session by name, then shows its progress.*

## What it does

- **Sleeps** in the island while no Claude Code session is running.
- **Marches** while Claude works, next to a dot spinner — or, when Claude has a plan or todo list, a progress ring with the step count.
- **Waves** beside an amber "!" when Claude needs your permission or has a question.
- **Jumps** beside a green check when a turn finishes, with how long it took.
- **Opens itself** for a few seconds when there is news: a new step, a permission request, a finished turn.
- **Hover** it for the current activity, the full step list and your other live sessions. **Right-click** for the menu (including Quit).
- **Click** it to go to the session it is showing: in the Claude desktop app if the session runs there or in Claude's cloud (on claude.ai if you don't have the desktop app), otherwise the terminal it was started from.
- **Takes turns** when several sessions are running. Every eight seconds the island moves on to the next one, scrolls its name through, blinks, and shows its progress. A session that needs you always jumps the queue. To follow just one, click it in the opened panel's session list or pick it from the right-click menu.
- **Shares the island.** When the island is empty, Clawd is inside it. When macOS shows something of its own there (Now Playing, a timer), he moves to a bubble just beside it and comes back afterwards.
- **Adapts to other displays.** On a display without an island, such as a Studio Display, Clawd sits in the menu bar to the left of your icons, which is where macOS puts its own Live Activities there.
- **Follows you to your iPhone**, if you set that up: a Live Activity in the phone's Dynamic Island and on its Lock Screen, pushed from your Mac. See [On your iPhone](#on-your-iphone-optional).
- **Shows cloud sessions too**, if you set up a relay of your own on Cloudflare's free plan. See [Cloud sessions](#cloud-sessions-optional).

## Requirements

- A MacBook with a Dynamic Island. Built and tested on one machine: a 16-inch PROLED MacBook Pro on macOS 27.2, with two Studio Displays attached. See [Other Macs](#other-macs).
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

## On your iPhone (optional)

![Clawd in the iPhone's Dynamic Island, expanded, and on the Lock Screen](docs/iphone.png)

Clawd can also appear in your iPhone's Dynamic Island and on its Lock Screen, wherever you are, as long as the Mac is awake and online.

- He appears once a turn has been running for about 20 seconds, or at once if Claude needs you. Quick back-and-forth never reaches the phone.
- "Needs you" and "Done" light up the phone with a sound.
- He leaves two minutes after the turn finishes.
- **Tap** him to go to the session. A cloud session opens on claude.ai: in the Claude app if it takes claude.ai links, otherwise in Safari. A session on your Mac can't be opened from the phone, so the tap opens Claude Code on claude.ai instead, where the session is listed if Remote Control is on for it. (A tap can only open the Clawd Island app, which passes the link straight on.)
- A Live Activity can't loop an animation, so on iPhone Clawd changes pose each time an update arrives instead of marching.

### What you need

- A paid [Apple Developer Program](https://developer.apple.com/programs/) membership. Apple only allows push notifications, which is how the Mac reaches the phone, for paid teams.
- An iPhone on iOS 18 or later, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

### Set up

1. **Push key.** At developer.apple.com → Certificates, IDs & Profiles → Keys, create a key with "Apple Push Notifications service (APNs)" ticked. Put the downloaded `AuthKey_XXXXXXXXXX.p8` in `~/.claude/clawd-island/`. It never leaves your Mac; keep it private.
2. **Signing.** Copy `ios/Config/Local.xcconfig.example` to `ios/Config/Local.xcconfig` and fill in your Team ID and a bundle identifier of your own.
3. **Build.** Run `./ios/setup.sh`, open `ios/ClawdIsland.xcodeproj`, and run the ClawdIsland scheme on your iPhone (trust the Mac and turn on Developer Mode when asked).
4. **Broadcast.** Back on developer.apple.com → Identifiers → your app → Push Notifications, tick **Broadcast Capability** and save.
5. **Pair.** In the iPhone app tap **Copy pairing code**. On the Mac, right-click Clawd and choose **Pair iPhone from Clipboard**. Universal Clipboard carries the code across if both devices use the same Apple ID; otherwise send it to the Mac any way you like and copy it there.

Clawd appears on the phone for a few seconds to confirm. After that, the island's right-click menu has **Send Test to iPhone** and a **Show on iPhone** switch.

### How the iPhone part works

There is no server. The Mac app talks to Apple Push Notification service itself, signing each request with your push key. It starts the Live Activity with a push-to-start notification and keeps it current over one broadcast channel, so nothing has to travel back from the phone. The pairing code is the only thing the phone hands over: its push-to-start token, plus which app and push environment it belongs to.

Tested with one iPhone (16 Pro Max, iOS 27.2) and in the iOS 27.2 simulator.

## Cloud sessions (optional)

Claude Code sessions in Claude's cloud can show up on the island as well, through a small relay you deploy to your own Cloudflare account (free plan). Each cloud session sends an encrypted summary of its progress to the relay, and a helper on your Mac hands it to the island. Setup is one script plus a paste into your cloud environment's settings; see [`relay/`](relay/README.md).

## How it works

**Progress comes from Claude Code hooks.** Eight hook events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `PreCompact`, `SessionEnd`) run `clawd-hook`, a small C program that forwards the event's JSON to the app over a Unix socket at `~/.claude/clawd-island/island.sock`. It prints nothing and always exits 0, so it cannot change what Claude does; it takes about 2 ms, and returns at once if the island isn't running. Step counts are read from the plan and todo tool calls Claude makes.

**Nothing leaves your Mac** unless you pair an iPhone. Without one the app makes no network connections at all, and it needs no permissions — no Accessibility, no Screen Recording. With one, the session's project name, current step and tool-call label go to Apple's push service on their way to your phone. The optional cloud relay only brings events in: a separate helper receives them from your own Cloudflare Worker, and nothing from your Mac's sessions goes out through it.

**Sharing the island.** macOS draws its own Live Activities in a pill that grows out from the camera, and offers no API for how wide that pill currently is. But the window server will say which window would take a click at any point (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`), and the system's island takes clicks exactly where its pill is. Clawd Island probes along the band four times a second to find the pill's real edges, and sits one window level below it so the system's content always draws on top.

**Other displays.** For displays without an island, the app owns a real but blank menu bar item. macOS keeps that slot clear of your other icons and of its own activity pill on every display, and reports where it put it; the app draws Clawd's pill over the slot on each island-less display. On the MacBook's own menu bar the item is just a little empty space.

**Which session, and where it lives.** A session's title is read from the tail of its transcript, where Claude Code records it. The hook forwarder adds one line to each event saying where the session runs (the desktop app's id for it, or the terminal), which is what a click uses to open it.

**Animation is free.** Clawd's poses are discrete Core Animation keyframes played by the window server, so the app idles at roughly 0% CPU and about 18 MB while he marches.

The Mac app is about 2,800 lines of Swift in [`Sources/`](Sources), plus the forwarder in [`hook/`](hook). The iPhone app is in [`ios/`](ios).

## Tuning

If the pill doesn't line up with your island, nudge it and restart the app:

```bash
defaults write local.clawd.island topInset 8
defaults write local.clawd.island pillHeight 40
```

## Other Macs

- **Displays without an island** (Studio Display and other external displays): Clawd appears in the menu bar. Tested with two Studio Displays next to the MacBook's own screen; not tested with the lid closed.
- **Notch MacBooks:** untested. The app reads the cutout from the same screen APIs, so Clawd and his status should appear either side of the notch, but the pill's shape was designed for the island.

## Limits

- Only Claude Code sessions show up. Chats in the Claude app or on claude.ai do not send hook events.
- A turn you interrupt sends no `Stop` event, so Clawd keeps working until the session goes quiet (10 minutes while thinking, 45 during a tool call) or you send another message.
- Opening a session from a click works for sessions in the Claude desktop app and in Claude's cloud. For a session in a terminal, the click brings that terminal app forward but can't pick the tab.
- On iPhone, a tap opens only cloud sessions themselves. For a session on your Mac it opens Claude Code on claude.ai, and the session is there only if Remote Control is on for it.
- On iPhone, nothing comes back from the phone: if you swipe the activity away, Clawd returns with the next long turn rather than straight away.
- This is an overlay window, not a real Live Activity: the macOS 27.2 SDK does not offer ActivityKit to Mac apps.

## Not affiliated with Anthropic

This is an unofficial, personal project. It is not made, endorsed or supported by Anthropic. "Claude" and "Claude Code" are trademarks of Anthropic.

## License

[MIT](LICENSE) — use it as you please.

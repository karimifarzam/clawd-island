# Clawd Island

A little pixel Claude that lives in your MacBook's Dynamic Island and shows what Claude Code is doing. Codex and Antigravity get their own figures: your Codex pet, and Gemini's sparkle.

![Clawd inside the empty island, and stepping aside for a system activity](docs/island.png)

*Left: asleep inside the empty island. Right: stepped aside while macOS shows its own audio activity.*

![Asleep, thinking, on step 2 of 3, waiting for you](docs/states.png)

*Asleep · thinking · on step 2 of 3 · waiting for you*

![Clawd in a Studio Display's menu bar, introducing a session by name](docs/menu-bar.png)

*On a Studio Display, in the menu bar, as it turns to the session "Fix flaky tests".*

![The island introducing the next session by name, then showing its progress](docs/switching.png)

*Taking turns: the island introduces the next session by name, then shows its progress.*

![The Agents window: one session waiting for an answer, the rest at work](docs/agents.png)

*The Agents window: every session in one place, and whichever needs you at the top.*

## What it does

- **Shows whose session it is.** Clawd for Claude Code, your own pet for Codex, and Gemini's sparkle for Antigravity. Each acts out the same moods, and the spinner, progress ring and step list take that agent's colour. See [Codex and Antigravity](#codex-and-antigravity).
- **Rests in the island** while nothing is going on, with nothing to its right until there is news. It's Clawd to begin with; after that, the figure of whichever agent was at work last (your Codex pet, Gemini's sparkle), remembered across restarts.
- **Marches** while Claude works, next to a dot spinner — or, when Claude has a plan or todo list, a progress ring with the step count.
- **Waves** beside an amber "!" when Claude needs your permission or has a question.
- **Jumps** beside a green check when a turn finishes, with how long it took.
- **Opens itself** for a few seconds when there is news: a new step, a permission request, a finished turn.
- **Hover** it for the current activity, the full step list and your other live sessions. **Right-click** for the menu (including Quit).
- **Click** it to go to the session it is showing: in the Claude desktop app if the session runs there or in Claude's cloud (on claude.ai if you don't have the desktop app), otherwise the terminal it was started from. With nothing going on, a click opens Claude Code: its page in the desktop app, or claude.ai/code without it. If your Codex pet or Gemini's sparkle is the one resting there, a click opens Codex or Antigravity instead.
- **Takes turns** when several sessions are running. Every eight seconds the island moves on to the next one, scrolls its name through, blinks, and shows its progress. A session that needs you always jumps the queue. To follow just one, click it in the opened panel's session list or pick it from the right-click menu.
- **Shows every agent in one place**, in a window or as a page in your browser: who needs you, who is at work and how far along, and what has finished since you last looked. See [All your agents](#all-your-agents).
- **Shares the island.** When the island is empty, Clawd is inside it. When macOS shows something of its own there (Now Playing, a timer), he moves to a bubble just beside it and comes back afterwards.
- **Adapts to other displays.** On a display without an island, such as a Studio Display, Clawd sits in the menu bar to the left of your icons, which is where macOS puts its own Live Activities there.
- **Follows you to your iPhone**, if you set that up: a Live Activity in the phone's Dynamic Island and on its Lock Screen, pushed from your Mac. See [On your iPhone](#on-your-iphone-optional).
- **Shows Claude Code's cloud sessions too**, and Codex or Antigravity on another machine of yours, if you set up a relay of your own on Cloudflare's free plan. See [Cloud sessions](#cloud-sessions-optional).

## Requirements

- A MacBook with a Dynamic Island. Built and tested on one machine: a 16-inch PROLED MacBook Pro on macOS 27.2, with two Studio Displays attached. See [Other Macs](#other-macs).
- At least one of [Claude Code](https://claude.com/claude-code) (desktop app or terminal), [Codex](https://openai.com/codex) (app, CLI or IDE extension) and [Antigravity](https://antigravity.google) (app, IDE or CLI).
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
4. Adds hooks so each agent reports to the island: Claude Code's in `~/.claude/settings.json`, Codex's in `~/.codex/hooks.json`, and Antigravity's in `~/.gemini/config/hooks.json`. Codex and Antigravity are only connected if they are on your Mac; install one later and run `./install.sh` again. Each file you already had is kept as `<name>.before-clawd-island`.

Two things to do once, by hand:

- **Codex** runs new hooks only after you trust them. In Codex, run `/hooks` (or open **Settings › Hooks** in the app) and trust the Clawd Island hooks. Codex asks again if they ever change.
- **Antigravity** reads its hooks when it starts, so restart it.

Run it again after pulling changes: it rebuilds the app whenever the sources are newer than the last build.

## All your agents

A window, and a page in your browser, where every open session lives: Claude Code, Codex and Antigravity, on this Mac and in the cloud. The two always show the same.

- **To open the window**, open Clawd Island from Spotlight or Finder, choose **Show All Agents** from the island's right-click menu, or click **Show all agents** in the opened island. While it is open the app has a Dock icon, with the number of agents that need you. ⌘Q closes the window and leaves the island; ⌥⌘Q quits the app.
- **To open the page**, choose **Open All Agents in Browser** from the same menu, or click the compass in the window. After the first time, that browser can go straight to `http://localhost:25293`; bookmark it, or keep it as a pinned tab.

What needs you comes first, in amber, with its question and a button that takes you there. Beside it is what's working, below that what has finished, and then the quiet ones, asleep. Every agent at work shows its plan, standing on the step it has come to, and under it what it did lately, as much as there is room for; tap the count beside its name to fold the plan away. Tap anywhere else on an agent to go to its session.

Both fit as many agents on the screen as they can and leave none of it empty: a bigger window has room for more agents, and more about each of them, rather than for bigger letters. They are made for a touchscreen as much as a mouse. Nothing waits for the pointer to pass over it, and every button answers to a finger within 44 points.

Drag an agent to put it where you want it among the others in its group. On the page, a finger rests on it for a moment first, since one that moves at once scrolls; ⌥← and ⌥→ move the agent that has the keyboard's focus. The window and the page share the one order, and it outlasts a restart. An agent that needs you still comes to the front, and goes back to its place once you've answered; a new one joins at the end of its group. **Agents › Arrange Automatically** in the menu bar goes back to the order the app keeps by itself: whoever has waited longest first, then those at work in the order they started, and the latest to finish first.

A finished session stays under **Finished** until you open it, send it something new, press **Clear**, or a day has passed.

| | On this Mac | In the cloud |
|---|---|---|
| **Claude Code** | Everything | Everything, with [the relay](#cloud-sessions-optional) |
| **Codex** | Everything, for what its own engine runs | Working, finished or needs you, while the Codex app is open. That includes **Work**, even on this Mac |
| **Antigravity** | Everything, except when it waits for your permission | Can't be shown |

Sessions that were already open when you installed the island show up too, by name and as working or quiet, until their next event fills in the rest.

## Uninstall

```bash
./uninstall.sh
```

A copy ships inside the app, so this works without the repository too:

```bash
~/Applications/Clawd\ Island.app/Contents/Resources/uninstall.sh
```

It removes the login item, the app, the hooks (from Claude Code, Codex and Antigravity) and `~/.claude/clawd-island`.

## On your iPhone (optional)

![Clawd in the iPhone's Dynamic Island, expanded, and on the Lock Screen](docs/iphone.png)

Clawd can also appear in your iPhone's Dynamic Island and on its Lock Screen, wherever you are, as long as the Mac is awake and online.

- In the phone's island he keeps to the left of the camera, with nothing on the right, so the island hardly grows. Long-press it for the step, the progress bar and the clock; the Lock Screen shows them too.
- Between turns he rests in the phone's island, asleep, just as on the Mac. It's Clawd to begin with, and afterwards the figure of whichever agent was at work last. He rests on the Lock Screen too; to have him leave between turns instead, switch off **Keep Clawd on iPhone Between Turns** in the island's right-click menu.
- He comes to life once a turn has been running for about 20 seconds, or at once if Claude needs you. Quick back-and-forth never reaches the phone.
- "Needs you" and "Done" light up the phone with a sound, and say whose session it is ("Codex needs you", "Antigravity is done").
- Codex and Antigravity sessions show figures of their own: Gemini's sparkle for Antigravity, and for Codex a small terminal, because your pet's picture can't travel in a push.
- Two minutes after the turn finishes, he goes back to resting.
- iOS ends a Live Activity after eight hours. The Mac starts him afresh before then, but only while you're using it, because a start lights up the phone: after a night away he's back when you are.
- **Tap** him, in the island or on the Lock Screen. With more than one session open on your Mac, or while he rests, that opens the Clawd Island app on its list of sessions. With just one, it goes straight to that session on claude.ai: in the Claude app if it takes claude.ai links, otherwise in Safari. A session on your Mac can't be opened from the phone, so for one of those the tap opens claude.ai/code, where it is listed if Remote Control is on for it; a Codex or Antigravity session opens the Clawd Island app. An open session counts even if it is quiet: the island's "3 sessions" line shows the number.
- A Live Activity can't loop an animation, so on iPhone Clawd changes pose each time an update arrives instead of marching.
- **The Clawd Island app** keeps an eye on every session on your Mac, not just the one in the island. Each shows its figure, what it's doing or what it needs from you, how long it has been at it, and how far through its plan it is (tap the bar for the steps). Tap a cloud session's card to go to it on claude.ai: in the Claude app if it takes claude.ai links, otherwise in Safari. **Open Claude Code**, below the list, opens claude.ai/code, where a session on your Mac is listed if Remote Control is on for it. Sessions that need you come first, then the ones at work, then finished and quiet ones. With more than one session open, the expanded island and the Lock Screen say how many ("3 sessions · 1 needs you").

### What you need

- A paid [Apple Developer Program](https://developer.apple.com/programs/) membership. Apple only allows push notifications, which is how the Mac reaches the phone, for paid teams.
- An iPhone on iOS 18 or later, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

### Set up

1. **Push key.** At developer.apple.com → Certificates, IDs & Profiles → Keys, create a key with "Apple Push Notifications service (APNs)" ticked. Put the downloaded `AuthKey_XXXXXXXXXX.p8` in `~/.claude/clawd-island/`. It never leaves your Mac; keep it private.
2. **Signing.** Copy `ios/Config/Local.xcconfig.example` to `ios/Config/Local.xcconfig` and fill in your Team ID and a bundle identifier of your own.
3. **Build.** Run `./ios/setup.sh`, open `ios/ClawdIsland.xcodeproj`, and run the ClawdIsland scheme on your iPhone (trust the Mac and turn on Developer Mode when asked).
4. **Broadcast.** Back on developer.apple.com → Identifiers → your app → Push Notifications, tick **Broadcast Capability** and save.
5. **Pair.** In the iPhone app tap **Copy pairing code**. On the Mac, right-click Clawd and choose **Pair iPhone from Clipboard**. Universal Clipboard carries the code across if both devices use the same Apple ID; otherwise send it to the Mac any way you like and copy it there.

Clawd appears on the phone for a few seconds to confirm, then settles down to rest there. After that, the island's right-click menu has **Send Test to iPhone** and switches for **Show on iPhone** and **Keep Clawd on iPhone Between Turns**.

**Updating from an earlier version:** after installing the new iPhone app, pair again (**Pair Again from Clipboard**). Its pairing code tells the Mac that it can show Clawd resting, and that it can send a new code by itself; until then the Mac keeps to the old way, where he leaves between turns. The list of sessions needs the new Mac app and the new iPhone app; with an older Mac app, the iPhone app shows just the session in the island.

### After a restart of the iPhone

The pairing code holds a token that iOS replaces now and then, and a restart of the phone is a usual moment for that. The Mac then goes on pushing to the old one, and Clawd stops turning up.

**With a relay** (see [Cloud sessions](#cloud-sessions-optional)), that puts itself right. The Mac tells the iPhone app where its relay is, and from then on the app sends the Mac its new token whenever it gets to run: when you open it, and when the Mac wakes it for a moment with a silent push. The Mac does that every 20 minutes or so while you're using it, when a turn starts on the phone (unless it has asked in the last 20 minutes), and at once when Apple refuses the old token. Apple holds the latest push for up to an hour for a phone that is switched off, so one is usually waiting when it comes back on. The Mac takes the new token and puts Clawd back. The app tells the Mac the same way when the figure has gone from the island though the Mac thought it was resting there, as after a restart that kept the token.

To switch it on: run `./relay/setup.sh` again (it redeploys the relay with the phone's inbox, and keeps the address and key), `./install.sh`, install the new iPhone app, and pair once more. The Mac's "Paired" message says whether the phone will send its new code by itself.

How soon he is back is up to iOS. It delivers a silent push only once the phone has been unlocked after the restart, lets fewer through in Low Power Mode or with Background App Refresh off for the app, and none to an app you have swiped away in the app switcher (until you open it again or restart the phone). Opening the app always does it at once. The Mac must be awake and online, as for everything else.

**Without a relay**, nothing travels from the phone to the Mac, so pair again by hand. Open the iPhone app: if the code has changed it says so at the top, with the button to copy the new one, and **Pair Again from Clipboard** on the Mac takes it. The island's right-click menu says the phone needs pairing again once Apple has refused the old code.

If neither has anything to say, the Mac itself may be asleep or offline, or Clawd is only missing until there is news: he is back with the next turn that runs for 20 seconds, or at once with **Send Test to iPhone**.

### How the iPhone part works

There is no server. The Mac app talks to Apple Push Notification service itself, signing each request with your push key. It starts the Live Activity with a push-to-start notification and keeps it current over one broadcast channel, so nothing has to travel back from the phone. The pairing code is the only thing the phone has to hand over: its push-to-start token, plus which app and push environment it belongs to.

With a relay, one thing does travel back: a report of the phone's current token, its ordinary push token (which the silent pushes go to), and how many of the Mac's activities are showing. The app seals it (AES-256-GCM) with a secret it made for the pairing code, so only your Mac can open one or have one accepted, and posts it to an address on your relay that only takes reports in. That address reaches the phone in the push that starts an activity, which Apple carries; it is made from the relay's secret address without giving it away, and nothing can be listened to there. The Mac takes a report only if it is newer than the last.

Apple's push service turns updates away when they come every second or two, as an agent's tool calls do, and also after an hour or so of one every twelve seconds. So "needs you" and "done" go out at once, a new step within a few seconds, and anything else every 15 seconds in a turn's first minute, every 30 for the next ten, and once a minute after that, each carrying whatever is true by the time it leaves. An update that is turned away all the same is sent again a little later. `~/.claude/clawd-island/iphone.log` records what was started, which alerts went out, and anything Apple refused.

The app's list of sessions travels the same way. Every push carries a compact summary of each session open on the Mac (up to eight, most pressing first, with up to six steps of each plan), and the app reads it from its own Live Activity. A push can hold only 4 KB, so when the list won't fit, the least pressing sessions lose their steps first, then their place, and are counted as "more" instead. Another session starting, finishing or moving on a step goes out within ten seconds; one that needs you takes the island, so that goes at once. The app keeps the last list it got, so it has something to show, marked with how old it is, when no activity is up.

Tested with one iPhone (16 Pro Max, iOS 27.2) and in the iOS 27.2 simulator.

## Cloud sessions (optional)

Claude Code sessions in Claude's cloud can show up on the island as well, through a small relay you deploy to your own Cloudflare account (free plan). Each cloud session sends an encrypted summary of its progress to the relay, and a helper on your Mac hands it to the island. Setup is one script plus a paste into your cloud environment's settings; see [`relay/`](relay/README.md). The same relay can carry Codex or Antigravity sessions from another machine of yours, such as a server you work on over SSH.

**Codex's cloud tasks need no relay.** They, and everything the Codex app calls Work, are run from OpenAI's side, where no hook of yours is run. The app logs when one starts, asks for something and ends, though, and the island follows that log. See [Codex and Antigravity](#codex-and-antigravity).

Antigravity's Remote Agents (**Remote** instead of **This Computer**) can't be shown: they are run from Google's side and leave no trace on your Mac. [`relay/`](relay/README.md#what-cant-be-shown) has the details.

## Codex and Antigravity

Both report to the island through hooks of their own, like Claude Code, and show up the same way: progress, steps, "needs you", "done", taking turns.

**Codex** shows your pet: the one selected in the Codex app under **Settings › Appearance › Pets**. It plays the row of its spritesheet that matches what Codex is doing: *running* while it works, *waiting* when it needs you, *jumping* when a turn is done, then *review*, and *idle* (dimmed, at half speed) while it sleeps.

The Codex app records the selection in `~/.codex/config.toml` (`selected-avatar-id`, under `[desktop]`), and the island reads the pet's spritesheet from wherever Codex keeps it:

- **A pet that comes with the app** (Codex, Dewey, Fireball, Hoots…) is inside the app itself, in `webview.asar`.
- **A pet of your own**, which Codex keeps in your ChatGPT account, is in the Codex app's cache on this Mac once the app has shown it. The island keeps a copy in `~/.claude/clawd-island/pets`, because a cache forgets.
- **A pet in `~/.codex/pets/`**, hatched with `/hatch` or downloaded, is in its folder.

A change of pet in Codex turns up on the island within 30 seconds. To show a different pet from the one Codex shows, name a built-in pet (`codex`, `dewey`, `fireball`, `hoots`, `null-signal`, `rocky`, `seedy`, `stacky`, `bsod`), a folder in `~/.codex/pets`, or the path of any folder with a `spritesheet.webp` in it:

```bash
defaults write local.clawd.island codexPet hoots
```

With nothing selected, the island shows the newest pet in `~/.codex/pets`, or else the Codex app's own first pet. With no pet to be found at all (the Codex CLI on its own, say), a small terminal stands in.

- Steps come from Codex's plan (`update_plan`). Codex offers that tool only when asked to: `codex exec -c tools.update_plan.enabled=true …`, or for every session, the app included, `[tools.update_plan]` with `enabled = true` in `~/.codex/config.toml`. Without it the Codex app still says what it is on, and the island shows that.
- **Needs you** lights up when Codex asks permission to run something, or asks you a question.
- Tasks that OpenAI runs (**Work**, on this Mac too, and **Work in › Cloud**) show up as working, needing you or finished, without steps or tool calls. A click opens the task in Codex, or on chatgpt.com for a Work conversation.
- Stopping a turn by hand puts the pet straight to sleep (Codex says so; Claude Code doesn't).
- `codex exec` ends its session as soon as its turn is done, so the island keeps showing **done** for a minute before letting the session go.
- A click brings up the terminal a Codex CLI session runs in, or else the Codex app.

**Antigravity** shows Gemini's four-pointed sparkle. It turns while Antigravity works, faster during tool calls, hops when it needs you, and twinkles when it's done.

- Antigravity's hooks speak a different dialect (a conversation instead of a session, model invocations instead of prompts); the app translates them.
- Steps come from Antigravity's own step list (`update_steps`), and between tool calls the island shows what Antigravity says it is on (`update_focus`).
- **Needs you** lights up when Antigravity asks you a question, and shows the question.
- When Antigravity starts a command in the background and stops to wait for it, it reports that it has stopped. The island keeps showing it at work, since it picks up again by itself, and says "done" only when nothing is left running. If the command never ends (a dev server, say), the sparkle goes to sleep after ten quiet minutes.
- A subagent's tool calls show under the conversation that started it.
- A click brings up the Antigravity app.
- Only conversations that run on this Mac (**This Computer**) show up. Antigravity runs no hooks for **Remote** conversations, so those can't be shown.
- Antigravity says nothing when a conversation is closed, so the island lets one go an hour after it last did anything.

## How it works

**Progress comes from hooks.** Claude Code's eight hook events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `PreCompact`, `SessionEnd`), and the matching events of Codex and Antigravity, run `clawd-hook`. It's a small C program that forwards the event's JSON to the app over a Unix socket at `~/.claude/clawd-island/island.sock`, with a note of which agent sent it. It always exits 0 and changes nothing: for Claude Code and Codex it prints nothing, and Antigravity, which expects an answer, gets the one that leaves things as they were (`allow` before a tool, which hands the call on to Antigravity's own permission rules). It takes about 2 ms, and returns at once if the island isn't running. Step counts are read from the plan and todo tool calls the agent makes.

**The rest comes from the agents' own records.** Every three seconds the app looks at what Claude Code (`~/.claude/sessions`), Codex (`~/.codex/session_index.jsonl`, `sqlite/codex.db`, `.codex-global-state.sqlite`, and the app's log in `~/Library/Logs/com.openai.codex`) and Antigravity (`~/.gemini/antigravity/conversation_summaries.db`) keep on this Mac, and reads what has changed. That gives it names, sessions no hook has reported, turns you stopped by hand, and the Codex tasks that OpenAI runs. It only ever reads them. None of these formats is documented, so an update to one of the apps can end this part; the hooks don't depend on it.

**The page is served by the app itself**, to this Mac only: it listens on `127.0.0.1`, so nothing on your network can reach it. Your sessions are sent only to a browser that has the key the app hands over when it opens the page (kept in `~/.claude/clawd-island/page.key`), so another website you visit can't read them.

**Nothing leaves your Mac** unless you pair an iPhone. Without one the app connects to nothing outside your Mac, and it needs no permissions — no Accessibility, no Screen Recording. With one, each open session's title (for some Codex tasks, how your first message began), project name, plan steps, current step and tool-call label go to Apple's push service on their way to your phone. The optional cloud relay only brings events in: a separate helper receives them from your own Cloudflare Worker, and nothing from your Mac's sessions goes out through it.

**Sharing the island.** macOS draws its own Live Activities in a pill that grows out from the camera, and offers no API for how wide that pill currently is. But the window server will say which window would take a click at any point (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`), and the system's island takes clicks exactly where its pill is. Clawd Island probes along the band four times a second to find the pill's real edges, and sits one window level below it so the system's content always draws on top.

**Other displays.** For displays without an island, the app owns a real but blank menu bar item. macOS keeps that slot clear of your other icons and of its own activity pill on every display, and reports where it put it; the app draws Clawd's pill over the slot on each island-less display. On the MacBook's own menu bar the item is just a little empty space.

**Which session, and where it lives.** A session's title is the one you gave it, or else the one Claude Code came up with; both are read from the tail of its transcript. The hook forwarder adds one line to each event saying where the session runs (the desktop app's id for it, or the terminal), which is what a click uses to open it.

**Animation is cheap.** Clawd's poses are discrete Core Animation keyframes played by the window server, so marching takes next to nothing from the app itself. With five agents at work and the Agents window open at 2064 × 1293, the whole app was measured at about 3.5% of one core and 79 MB.

The Mac app is about 7,100 lines of Swift in [`Sources/`](Sources), plus the forwarder in [`hook/`](hook) and the page in [`web/`](web). The iPhone app is in [`ios/`](ios).

## Tuning

To do without the page, or to have it at another port, and restart the app:

```bash
defaults write local.clawd.island page -bool false
```

```bash
defaults write local.clawd.island pagePort 25300
```

To try a build without touching the island you have running, give it a home of its own. It shows the window and the page, no island, and reads its records and socket from that folder. The page needs a port of its own too:

```bash
CLAWD_ISLAND_HOME=/tmp/clawd-trial "build/Clawd Island.app/Contents/MacOS/ClawdIsland" -pagePort 25294
```

To keep the island out of sight until a session opens, as it used to be, and restart the app:

```bash
defaults write local.clawd.island alwaysShow -bool false
```

To see exactly what each agent sends (to work out why one doesn't show up, say), record every event as it arrives, and restart the app. The file holds your prompts and tool calls, so delete it when you're done, and turn the log off again with `defaults delete local.clawd.island eventLog`:

```bash
defaults write local.clawd.island eventLog ~/clawd-events.log
```

If the pill doesn't line up with your island, nudge it and restart the app. `overhang` is how far the pill hangs below the menu bar to cover the bottom of the camera's housing:

```bash
defaults write local.clawd.island topInset 8
defaults write local.clawd.island pillHeight 40
defaults write local.clawd.island overhang 2
```

## Other Macs

- **Displays without an island** (Studio Display and other external displays): Clawd appears in the menu bar. Tested with two Studio Displays next to the MacBook's own screen; not tested with the lid closed.
- **Notch MacBooks:** untested. The app reads the cutout from the same screen APIs, so Clawd and his status should appear either side of the notch, but the pill's shape was designed for the island.

## Limits

- Only Claude Code, Codex and Antigravity sessions show up. Chats in the Claude app or on claude.ai, ChatGPT and Gemini do not send hook events.
- Codex tasks that OpenAI runs are known only from the Codex app's log, so the app has to be open, and there are gaps. With Codex in front, the end of a cloud task isn't logged: the island takes a minute of silence for it, without a **Done**. In a Work conversation only the first message's start is logged: later ones show up when they finish, or need you.
- Antigravity's Remote Agents don't show up anywhere: they leave no trace on your Mac. Choose **This Computer** in Antigravity.
- Antigravity has no hook for "waiting for your permission", so the island can't show that it needs you then; it shows the tool it's about to run. It does show when Antigravity asks you a question.
- An Antigravity conversation outside a project has no folder, so the island calls it "Antigravity".
- Codex's hooks only run once you've trusted them in Codex (`/hooks`).
- A Codex pet kept in your ChatGPT account can be shown only after the Codex app has shown it on this Mac, which is when its artwork is downloaded. Until then the Codex app's own first pet stands in. The island never downloads anything itself.
- On iPhone, a Codex session shows a small terminal rather than your pet, and the card of a Codex or Antigravity session has nowhere to go when tapped.
- A turn you interrupt sends no `Stop` event. For a session on this Mac, Claude Code's own record says so, and Clawd goes to sleep within about 15 seconds. In the cloud there is no such record, so he keeps working until the session goes quiet (10 minutes while thinking, 45 during a tool call) or you send another message.
- Opening a session from a click works for sessions in the Claude desktop app and in Claude's cloud. For a session in a terminal, the click brings that terminal app forward but can't pick the tab.
- On iPhone, only cloud sessions open the session itself. For one on your Mac, a tap or **Open Claude Code** opens claude.ai/code, and the session is there only if Remote Control is on for it.
- On iPhone, nothing comes back from the phone: if you swipe the activity away, Clawd returns with the next long turn rather than straight away.
- On iPhone, the list of sessions is for watching: nothing goes back to the Mac, so you can't answer a permission prompt or send a message from it. Open a cloud session on claude.ai for that. It is as fresh as the last push ("needs you" and "done" at once, other news within seconds, the rest within a minute), and while no activity is up (swiped away, or resting switched off between turns) it shows the last list it got.
- This is an overlay window, not a real Live Activity: the macOS 27.2 SDK does not offer ActivityKit to Mac apps.

## Not affiliated with Anthropic

This is an unofficial, personal project. It is not made, endorsed or supported by Anthropic, OpenAI or Google. "Claude" and "Claude Code" are trademarks of Anthropic; "Codex" is a trademark of OpenAI; "Antigravity" and "Gemini" are trademarks of Google.

## License

[MIT](LICENSE) — use it as you please.

import AppKit
import Combine

/// What the phone shows. The keys of `json` are the wire format of the Live Activity's
/// content state — keep them in step with ClawdActivityAttributes.ContentState in ios/Shared.
struct PhoneState: Equatable {
    var phase: String
    var headline: String
    var detail: String
    var project: String
    var stepsDone: Int
    var stepsTotal: Int
    var startedAt: Double
    var finishedAfter: Double
    /// Where a tap on the phone's activity takes you. Empty: it just opens the iPhone app.
    var link = ""
    /// Whose session it is: named in the alerts, and sent so the phone can draw that agent's figure.
    var agent = Agent.claude

    /// Claude Code on claude.ai, where a session from this Mac is listed if Remote Control is
    /// on for it. The phone can't reach a session on this Mac any other way.
    static let claudeCodeLink = "https://claude.ai/code"

    init(phase: String, headline: String, detail: String, project: String,
         stepsDone: Int = 0, stepsTotal: Int = 0, startedAt: Double = 0, finishedAfter: Double = 0) {
        self.phase = phase
        self.headline = headline
        self.detail = detail
        self.project = project
        self.stepsDone = stepsDone
        self.stepsTotal = stepsTotal
        self.startedAt = startedAt
        self.finishedAfter = finishedAfter
    }

    init(_ s: Session) {
        switch s.phase {
        case .waiting: phase = "waiting"
        case .done, .idle: phase = "done"
        case .thinking: phase = "thinking"
        case .working: phase = "working"
        }
        headline = String(s.headline.prefix(80))
        detail = String(s.subline.prefix(80))
        project = s.project
        stepsDone = s.completed
        stepsTotal = s.total
        startedAt = s.turnStart?.timeIntervalSince1970 ?? 0
        if let start = s.turnStart, let end = s.turnEnd {
            finishedAfter = end.timeIntervalSince(start)
        } else {
            finishedAfter = 0
        }
        // A cloud session opens itself on claude.ai; one on this Mac can only point there. Codex
        // and Antigravity sessions have nowhere to go on the phone, so a tap opens the app.
        agent = s.agent
        if s.agent == .claude {
            link = SessionStore.cloudLinks(s.remoteSession)?.web.absoluteString ?? Self.claudeCodeLink
        }
    }

    /// Between turns: the figure of whoever was at work last, resting on its own. A tap opens Claude Code.
    static func resting(_ agent: Agent, on machine: String) -> PhoneState {
        var state = PhoneState(phase: "resting", headline: "All quiet", detail: "Tap to open Claude Code", project: machine)
        state.agent = agent
        state.link = claudeCodeLink
        return state
    }

    var isResting: Bool { phase == "resting" }

    func json(beat: Int) -> [String: Any] {
        var json: [String: Any] = [
            "phase": phase, "headline": headline, "detail": detail, "project": project,
            "stepsDone": stepsDone, "stepsTotal": stepsTotal,
            "startedAt": startedAt, "finishedAfter": finishedAfter, "beat": beat,
            "agent": agent.rawValue]
        if !link.isEmpty { json["link"] = link }
        return json
    }
}

/// Mirrors the island onto a paired iPhone as a Live Activity.
///
/// One activity follows the session the island would show without taking turns. It starts once a turn has been
/// running for a little while (quick back-and-forth never reaches the phone) or the moment
/// the agent needs you, and is kept up to date over a broadcast channel. A couple of minutes
/// after the turn finishes, the figure goes back to resting there on its own, as it does in the
/// Mac's island (or, with an iPhone app too old for that, or resting switched off, the activity
/// ends). Each long turn starts a fresh activity, so one you swiped away comes back with it:
/// nothing comes back from the phone to say it has gone.
///
/// iOS ends an activity after eight hours. A resting one is started afresh before then, but
/// only while someone is at the Mac, because a start lights up the phone.
///
/// Apple's push service turns updates away ("too many requests") when they come every second
/// or two, as an agent's tool calls do, and also after an hour of one every twelve seconds. So
/// only "needs you" and "done" go out at once; a new step waits a few seconds; anything else
/// waits longer, and longer still the longer the turn has run. Each update carries whatever is
/// true by the time it leaves. One that is turned away is tried again, a little later each time.
@MainActor
final class PhoneBridge {
    private let store: SessionStore
    private var pairing: PhonePairing?
    private var client: APNsClient?
    private var watching: AnyCancellable?

    private var live = false
    /// The activity on the phone shows the figure resting between turns.
    private var resting = false
    private var liveSince = Date.distantPast
    private var sent: PhoneState?
    private var lastSend = Date.distantPast
    private var beat = 0
    private var startWork: DispatchWorkItem?
    private var updateWork: DispatchWorkItem?
    private var updateDue = Date.distantFuture
    /// Ends the turn on the phone once "done" has been seen for a while.
    private var finishWork: DispatchWorkItem?
    /// Checks every few minutes whether the resting activity needs starting afresh.
    private var restTimer: Timer?
    /// A resting activity iOS refused to start isn't asked for again before this.
    private var restRetryAfter = Date.distantPast
    /// The phone may still show an activity from before this app last started (it rests there
    /// now), which the first start here ends, so the two don't sit side by side.
    private var leftover = true
    /// Nothing goes out before this: set when Apple's push service has turned an update away.
    private var quietUntil = Date.distantPast
    private var backoff: TimeInterval = 0

    /// A turn shorter than this never starts an activity.
    static let startDelay: TimeInterval = 20
    /// Routine updates (a new tool call) go out at most this often, at low priority: often at
    /// first, when you are most likely to be watching, then less and less.
    private var routineInterval: TimeInterval {
        let age = Date().timeIntervalSince(liveSince)
        return age < 60 ? 15 : (age < 10 * 60 ? 30 : 60)
    }
    /// A new step, or getting back to work after waiting for you, goes out at most this often.
    static let stepInterval: TimeInterval = 4
    /// How long "Done" stays in the island before the figure goes back to resting (or the activity ends).
    static let lingerAfterDone: TimeInterval = 120
    /// iOS ends an activity after eight hours; start a fresh one before that.
    static let maxLifetime: TimeInterval = 7.5 * 3600

    private static var file: String { Paths.dir + "/iphone.json" }
    private static var log: String { Paths.dir + "/iphone.log" }

    init(store: SessionStore) {
        self.store = store
        if let data = FileManager.default.contents(atPath: Self.file),
           let saved = try? JSONDecoder().decode(PhonePairing.self, from: data) {
            pairing = saved
            connect()
        }
        watching = store.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.evaluate() }
        }
        // Puts the figure on the phone to rest at launch, and keeps it there.
        DispatchQueue.main.async { [weak self] in self?.evaluate() }
        let timer = Timer(timeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        restTimer = timer
    }

    // MARK: Pairing (driven from the island's menu)

    var pairedDevice: String? { pairing?.device }
    var hasKey: Bool { APNsClient.findKey(in: Paths.dir) != nil }

    var isEnabled: Bool {
        get { pairing?.enabled ?? false }
        set {
            guard pairing != nil else { return }
            pairing?.enabled = newValue
            save()
            if newValue { evaluate() } else { end() }
        }
    }

    /// The paired phone's app can show the figure resting between turns.
    var canRest: Bool { pairing?.canRest ?? false }

    /// Whether the figure stays on the phone between turns, resting in its Dynamic Island. On
    /// unless switched off, once the phone's app can show it.
    var keepsResting: Bool {
        get { canRest && (pairing?.rest ?? true) }
        set {
            guard pairing != nil else { return }
            pairing?.rest = newValue
            save()
            if newValue { evaluate() } else if resting { end() }
        }
    }

    /// Reads a pairing code from the clipboard, sets up the channel, and says hello on the phone.
    /// Returns a sentence for the user either way.
    func pairFromClipboard() async -> String {
        guard let text = NSPasteboard.general.string(forType: .string),
              var fresh = PhonePairing.decode(pairingCode: text) else {
            return "The clipboard doesn't hold a pairing code. Open Clawd Island on your iPhone, tap Copy pairing code, wait a moment for it to reach this Mac, and try again."
        }
        guard let keyFile = APNsClient.findKey(in: Paths.dir) else {
            return "Your push key is missing. Download the AuthKey_….p8 file from your Apple Developer account and put it in \(Paths.dir)."
        }
        do {
            // Keep the channel when re-pairing the same app; otherwise make a new one.
            if let old = pairing, old.bundle == fresh.bundle, old.environment == fresh.environment {
                fresh.channel = old.channel
            }
            fresh.rest = pairing?.rest
            var client = try APNsClient(pairing: fresh, keyFile: keyFile)
            if fresh.channel == nil {
                fresh.channel = try await client.createChannel()
                client = try APNsClient(pairing: fresh, keyFile: keyFile)
            }
            pairing = fresh
            self.client = client
            save()

            let hello = PhoneState(phase: "done", headline: "Paired with \(Self.machine)",
                                   detail: "Clawd appears here while Claude works.", project: "Clawd Island")
            let started = launch(hello, title: "Clawd Island", text: "Paired with \(Self.machine).")
            scheduleFinish(after: 12)
            try await started?.value
            record("paired with \(fresh.device)\(fresh.canRest ? "" : " (its app is too old to rest between turns)")")
            return "Paired with \(fresh.device). Clawd should appear in its Dynamic Island for a few seconds now."
        } catch {
            forget()
            record("pairing failed: \(error)")
            return "Pairing didn't work. \(error)"
        }
    }

    /// Scripting hooks, sent over the island's socket: `_PhonePair` pairs from the clipboard and
    /// writes the outcome to `path`; `_PhoneTest` plays the test session.
    func control(_ name: String, _ event: [String: Any]) {
        switch name {
        case "_PhonePair":
            Task {
                let message = await pairFromClipboard()
                if let path = event["path"] as? String { try? message.write(toFile: path, atomically: true, encoding: .utf8) }
            }
        case "_PhoneTest":
            sendTest(as: Agent(rawValue: event["agent"] as? String ?? "") ?? .claude)
        default:
            break
        }
    }

    /// Plays a short pretend session on the phone, with the figure of the agent named.
    func sendTest(as agent: Agent = .claude) {
        guard pairing?.channel != nil, !live || resting else { return }
        let start = Date().timeIntervalSince1970
        var first = PhoneState(phase: "working", headline: "Test from \(Self.machine)", detail: "Checking the connection",
                               project: "Clawd Island", stepsDone: 0, stepsTotal: 2, startedAt: start)
        first.agent = agent
        if agent == .claude { first.link = PhoneState.claudeCodeLink }  // so a tap on the test can be tried too
        guard let started = launch(first, title: "Clawd Island", text: "Test from \(Self.machine).") else { return }
        scheduleFinish(after: 20)
        Task {
            do {
                try await started.value
                record("test started (\(agent.rawValue))")
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                var next = first
                next.stepsDone = 1
                next.detail = "Still here"
                send(next, priority: 10, alert: nil)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                next.phase = "done"
                next.headline = "Done"
                next.detail = "The connection works."
                next.stepsDone = 2
                next.finishedAfter = 10
                send(next, priority: 10, alert: nil)
            } catch {
                forget()
                record("test failed: \(error)")
            }
        }
    }

    private func connect() {
        guard let pairing, let keyFile = APNsClient.findKey(in: Paths.dir) else { return }
        client = try? APNsClient(pairing: pairing, keyFile: keyFile)
    }

    private func save() {
        guard let pairing, let data = try? JSONEncoder().encode(pairing) else { return }
        FileManager.default.createFile(atPath: Self.file, contents: data, attributes: [.posixPermissions: 0o600])
    }

    // MARK: Following the island

    private func evaluate() {
        guard client != nil, let pairing, pairing.enabled, pairing.channel != nil else { return }
        let session = store.steady
        // The phone is following a turn (rather than resting, or showing nothing).
        let following = live && !resting

        if let s = session, s.isActive {
            finishWork?.cancel()
            finishWork = nil
            let state = PhoneState(s)
            if following {
                if Date().timeIntervalSince(liveSince) > Self.maxLifetime {
                    start(state)  // afresh, before iOS ends this one
                } else {
                    push(state)
                }
            } else if s.phase == .waiting {
                // Claude needs you: worth the phone's attention however short the turn.
                startWork?.cancel()
                startWork = nil
                start(state)
            } else if startWork == nil {
                let age = s.turnStart.map { Date().timeIntervalSince($0) } ?? 0
                let work = DispatchWorkItem { [weak self] in
                    self?.startWork = nil
                    self?.startIfStillBusy()
                }
                startWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, Self.startDelay - age), execute: work)
            }
        } else {
            startWork?.cancel()
            startWork = nil
            if following {
                if let s = session, s.phase == .done {
                    push(PhoneState(s))
                    if finishWork == nil { scheduleFinish(after: Self.lingerAfterDone) }
                } else if finishWork == nil {
                    finish()
                }
            } else if keepsResting {
                keepResting()
            }
        }
    }

    private func startIfStillBusy() {
        guard !live || resting, let s = store.steady, s.isActive else { return }
        start(PhoneState(s))
    }

    /// What the phone should show right now, if anything.
    private var picture: PhoneState? {
        if resting { return restingState }
        guard let s = store.steady, s.phase != .idle else { return nil }
        return PhoneState(s)
    }

    private var restingState: PhoneState {
        .resting(store.figure ?? store.lastUsed, on: Self.machine)
    }

    /// A turn worth following: a fresh activity for it, in place of whatever the phone showed.
    private func start(_ state: PhoneState) {
        let waiting = state.phase == "waiting"
        guard let started = launch(state, title: waiting ? "\(state.agent.name) needs you" : "\(state.agent.name) is working",
                                   text: "\(state.headline) · \(state.project)", sound: waiting) else { return }
        Task {
            do {
                try await started.value
                record("started: \(state.agent.name) \(waiting ? "needs you" : "is working")")
                // The phone subscribes to the channel a moment after it starts; send the
                // current picture again once it has, in case an early update slipped past.
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if live, let now = picture { send(now, priority: 5, alert: nil) }
            } catch {
                record("start failed: \(error)")
                forget()
            }
        }
    }

    /// Between turns the figure rests on the phone. It is started when there is none (at launch,
    /// on pairing, after iOS has ended one) and again before iOS's eight hours are up, but only
    /// while someone is at the Mac: a start lights up the phone, so it shouldn't come in the night.
    private func keepResting() {
        let state = restingState
        if live {
            if Date().timeIntervalSince(liveSince) > Self.maxLifetime {
                if Self.someoneIsAround { startResting(state) }
            } else {
                push(state)  // whoever rests there may have changed, after a short turn of another agent's
            }
        } else if Self.someoneIsAround, Date() > restRetryAfter {
            startResting(state)
        }
    }

    private func startResting(_ state: PhoneState) {
        guard let started = launch(state, title: "Clawd Island", text: "Resting here until there's news. Tap to open Claude Code.") else { return }
        Task {
            do {
                try await started.value
                record("resting (\(state.agent.rawValue))")
            } catch {
                record("rest failed: \(error)")
                forget()
                restRetryAfter = Date().addingTimeInterval(30 * 60)
            }
        }
    }

    /// The turn the phone followed is over: the figure goes back to resting there, or leaves.
    private func finish() {
        finishWork?.cancel()
        finishWork = nil
        guard live, keepsResting else {
            end()
            return
        }
        resting = true
        updateWork?.cancel()
        updateWork = nil
        send(restingState, priority: 5, alert: nil)
    }

    /// Shows `state` in a fresh activity. Whatever the phone showed before is ended first, and
    /// given a moment, so that its end can't catch the new one. The returned task fails if Apple
    /// refused the start.
    private func launch(_ state: PhoneState, title: String, text: String, sound: Bool = false) -> Task<Void, Error>? {
        guard let client else { return nil }
        let previous = live || leftover ? endBody() : nil
        leftover = false
        noteStarted(state)
        return Task {
            if let previous {
                try? await client.broadcast(body: previous, priority: 10)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            try await client.start(body: startBody(state, title: title, text: text, sound: sound))
        }
    }

    private func noteStarted(_ state: PhoneState) {
        live = true
        resting = state.isResting
        liveSince = Date()
        sent = state
        lastSend = Date()
    }

    /// Nothing is on the phone after all (a start was refused).
    private func forget() {
        live = false
        resting = false
        sent = nil
    }

    /// Whether someone has used this Mac in the last quarter of an hour.
    private static var someoneIsAround: Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 15 * 60
    }

    /// "Needs you" and "done" go out at once; a new step in a few seconds; a new tool-call label waits its turn.
    private func push(_ state: PhoneState) {
        guard state != sent else { return }
        var wait: TimeInterval = 0
        if let sent {
            let since = Date().timeIntervalSince(lastSend)
            if state.phase != sent.phase, state.phase == "waiting" || state.phase == "done" {
                wait = 0
            } else if state.stepsDone != sent.stepsDone || state.stepsTotal != sent.stepsTotal
                        || sent.phase == "waiting" || sent.phase == "done" {
                wait = Self.stepInterval - since
            } else {
                // Thinking and working take turns with every tool call: not news.
                wait = routineInterval - since
            }
        }
        scheduleUpdate(after: max(wait, quietUntil.timeIntervalSinceNow, 0))
    }

    /// Sends the picture as it stands, no later than `seconds` from now.
    private func scheduleUpdate(after seconds: TimeInterval) {
        let due = Date().addingTimeInterval(seconds)
        if updateWork != nil, updateDue <= due { return }
        updateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.updateWork = nil
            self?.flush()
        }
        updateWork = work
        updateDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func flush() {
        guard live, let state = picture, state != sent else { return }
        let alert = alert(for: state)
        let news = alert != nil || sent.map { state.stepsDone != $0.stepsDone || state.stepsTotal != $0.stepsTotal } ?? false
        send(state, priority: news ? 10 : 5, alert: alert)
    }

    private func alert(for state: PhoneState) -> [String: Any]? {
        guard state.phase != sent?.phase else { return nil }
        switch state.phase {
        case "waiting":
            return ["title": "\(state.agent.name) needs you", "body": "\(state.headline) · \(state.project)", "sound": "default"]
        case "done":
            return ["title": "\(state.agent.name) is done", "body": state.detail.isEmpty ? state.project : state.detail, "sound": "default"]
        default:
            return nil
        }
    }

    private func scheduleFinish(after seconds: TimeInterval) {
        finishWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.finishWork = nil
            self?.finish()
        }
        finishWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Takes the activity off the phone.
    private func end() {
        updateWork?.cancel()
        updateWork = nil
        backoff = 0
        quietUntil = .distantPast
        finishWork?.cancel()
        finishWork = nil
        guard live, let client, let body = endBody() else { return }
        forget()
        Task {
            do { try await client.broadcast(body: body, priority: 10) } catch { record("end failed: \(error)") }
        }
    }

    private func endBody() -> Data? {
        let last = sent ?? PhoneState(phase: "done", headline: "Done", detail: "", project: "")
        let now = Date().timeIntervalSince1970
        let aps: [String: Any] = ["timestamp": Int(now), "event": "end", "content-state": last.json(beat: beat), "dismissal-date": Int(now)]
        return try? JSONSerialization.data(withJSONObject: ["aps": aps])
    }

    // MARK: Payloads

    private func send(_ state: PhoneState, priority: Int, alert: [String: Any]?) {
        guard let client else { return }
        beat += 1
        sent = state
        lastSend = Date()
        let now = Date().timeIntervalSince1970
        var aps: [String: Any] = [
            "timestamp": Int(now), "event": "update",
            "content-state": state.json(beat: beat),
        ]
        // If updates stop arriving mid-turn (Mac asleep, phone offline), the activity says so.
        // Resting, there's nothing to wait for.
        if !state.isResting { aps["stale-date"] = Int(now + 20 * 60) }
        if let alert { aps["alert"] = alert }
        guard let body = try? JSONSerialization.data(withJSONObject: ["aps": aps]) else { return }
        let title = alert?["title"] as? String
        Task {
            do {
                try await client.broadcast(body: body, priority: priority)
                backoff = 0
                if let title { record("alert sent: \(title)") }
            } catch {
                record("update failed: \(error)")
                turnedAway(state)
            }
        }
    }

    /// An update didn't get through, most often because Apple's push service had had too many.
    /// The phone still shows the picture before it, so try again later, with whatever is true by then.
    private func turnedAway(_ state: PhoneState) {
        guard live else { return }
        backoff = min(180, max(10, backoff * 2))
        quietUntil = Date().addingTimeInterval(backoff)
        if sent == state { sent = nil }
        scheduleUpdate(after: backoff)
    }

    private func startBody(_ state: PhoneState, title: String, text: String, sound: Bool = false) -> Data {
        beat += 1
        let now = Date().timeIntervalSince1970
        var alert: [String: Any] = ["title": title, "body": text]
        if sound { alert["sound"] = "default" }
        var aps: [String: Any] = [
            "timestamp": Int(now), "event": "start",
            "content-state": state.json(beat: beat),
            "attributes-type": "ClawdActivityAttributes",
            "attributes": ["machine": Self.machine],
            "input-push-channel": pairing?.channel ?? "",
            "alert": alert,
        ]
        if !state.isResting { aps["stale-date"] = Int(now + 20 * 60) }
        return (try? JSONSerialization.data(withJSONObject: ["aps": aps])) ?? Data()
    }

    private static var machine: String { Host.current().localizedName ?? "your Mac" }

    /// A small rolling log, for working out why the phone stayed quiet.
    private func record(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = Data("\(stamp)  \(line)\n".utf8)
        if let size = (try? FileManager.default.attributesOfItem(atPath: Self.log))?[.size] as? Int, size > 200_000 {
            try? FileManager.default.removeItem(atPath: Self.log)
        }
        if let handle = FileHandle(forWritingAtPath: Self.log) {
            handle.seekToEndOfFile()
            handle.write(entry)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: Self.log, contents: entry, attributes: [.posixPermissions: 0o600])
        }
    }
}

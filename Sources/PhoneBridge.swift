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
    /// The session on claude.ai, for a tap on the phone's activity when it is the only one open.
    /// Empty: there is nowhere to go but the iPhone app.
    var link = ""
    /// Whose session it is: named in the alerts, and sent so the phone can draw that agent's figure.
    var agent = Agent.claude
    /// Every session open on this Mac, for the phone's app to list: not only the one above.
    /// Nil leaves the list out of the push (the pairing hello and the test have none to show).
    var sessions: [PhoneSession]? = nil
    /// Sessions open beyond those listed, which there wasn't room for.
    var moreSessions = 0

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
        project = String(s.project.prefix(60))
        stepsDone = s.completed
        stepsTotal = s.total
        startedAt = s.turnStart?.timeIntervalSince1970 ?? 0
        if let start = s.turnStart, let end = s.turnEnd {
            finishedAfter = end.timeIntervalSince(start)
        } else {
            finishedAfter = 0
        }
        // A cloud session opens itself on claude.ai; one on this Mac can only point there. Codex
        // and Antigravity sessions have nowhere to go on the phone.
        agent = s.agent
        if s.agent == .claude {
            link = SessionStore.cloudLinks(s.remoteSession)?.web.absoluteString ?? Self.claudeCodeLink
        }
    }

    /// Between turns: the figure of whoever was at work last, resting on its own.
    static func resting(_ agent: Agent, on machine: String) -> PhoneState {
        var state = PhoneState(phase: "resting", headline: "All quiet", detail: "Tap to see your sessions", project: machine)
        state.agent = agent
        return state
    }

    var isResting: Bool { phase == "resting" }

    /// The list of sessions, as much of it as is news: one opening or closing, needing you,
    /// finishing, or moving on a step. Thinking and working take turns with every tool call, so
    /// they count as one.
    var milestones: [String] {
        (sessions ?? []).map { "\($0.id) \($0.phase == "thinking" ? "working" : $0.phase) \($0.stepsDone)/\($0.stepsTotal)" }
            .sorted() + ["+\(moreSessions)"]
    }

    /// Makes the list of sessions smaller, for a push that is `excess` bytes too big. Long step
    /// titles are cut first, then the longest plans lose the steps farthest from the one in
    /// flight. Only when every plan is down to a few steps do whole plans go, the least pressing
    /// session's first, and then the least pressing sessions. False once there's nothing left to take.
    mutating func shed(_ excess: Int) -> Bool {
        guard var list = sessions, !list.isEmpty else { return false }
        var saved = 0
        for i in list.indices.reversed() where saved < excess { saved += list[i].shortenTitles() }
        while saved < excess,
              let i = list.indices.reversed().filter({ list[$0].stepTitles.count > PhoneSession.stepWindow })
                  .max(by: { list[$0].stepTitles.count < list[$1].stepTitles.count }) {
            saved += list[i].dropFarthestStep()
        }
        if saved > 0 {
            sessions = list
            return true
        }
        if let i = list.lastIndex(where: { !$0.stepTitles.isEmpty }) {
            list[i].stepTitles = []
            list[i].stepMarks = ""
        } else {
            list.removeLast()
            moreSessions += 1
        }
        sessions = list
        return true
    }

    func json(beat: Int) -> [String: Any] {
        var json: [String: Any] = [
            "phase": phase, "headline": headline, "detail": detail, "project": project,
            "stepsDone": stepsDone, "stepsTotal": stepsTotal,
            "startedAt": startedAt, "finishedAfter": finishedAfter, "beat": beat,
            "agent": agent.rawValue,
            // So the phone's app can say how long ago it heard from this Mac.
            "sentAt": Int(Date().timeIntervalSince1970)]
        // Only with this session alone: with more, a tap opens the iPhone app's list to choose from.
        // (Any iPhone app opens itself when there is no link; older ones follow one they're sent.)
        if !link.isEmpty, (sessions ?? []).count + moreSessions <= 1 { json["link"] = link }
        if let sessions {
            json["sessions"] = sessions.map(\.json)
            if moreSessions > 0 { json["moreSessions"] = moreSessions }
        }
        return json
    }
}

/// One session in the list the phone's app shows. The keys of `json` are short, because a push
/// carries at most 4 KB — keep them in step with SessionSummary in ios/Shared.
struct PhoneSession: Equatable {
    /// The end of the session's id: enough to tell this Mac's sessions apart.
    var id: String
    var agent: Agent
    /// "thinking", "working", "waiting", "done" or "idle" (open, between turns).
    var phase: String
    /// The session's title, or its folder until it has one.
    var name: String
    /// The folder, when the name is a title.
    var folder: String
    var headline: String
    var detail: String
    var stepsDone: Int
    var stepsTotal: Int
    /// Unix seconds; 0 if unknown.
    var startedAt: Int
    var finishedAfter: Int
    /// When the session took up its phase, in Unix seconds: how long it has waited for you, say.
    var since: Int
    /// The session on claude.ai, for a cloud session.
    var link: String
    /// The plan, each step's mark (c done, i in progress, p to do) and title: all of it, unless the
    /// push has no room (see `PhoneState.shed`). Then it is a stretch around the step in flight,
    /// starting at `firstStep`.
    var firstStep: Int
    var stepMarks: String
    var stepTitles: [String]
    /// The step in flight, or the next one, or the last. Not sent.
    private var focus: Int

    /// A plan is cut down to no fewer steps than this before other things give way.
    static let stepWindow = 6
    private static let titleLength = 80, shortTitleLength = 40

    init(_ s: Session) {
        id = String(s.id.suffix(12))
        agent = s.agent
        switch s.phase {
        case .idle: phase = "idle"
        case .done: phase = "done"
        case .thinking: phase = "thinking"
        case .working: phase = "working"
        case .waiting: phase = "waiting"
        }
        name = String(s.name.prefix(40))
        folder = s.title.isEmpty ? "" : String(s.project.prefix(30))
        headline = String(s.headline.prefix(60))
        detail = String(s.subline.prefix(60))
        stepsDone = s.completed
        stepsTotal = s.total
        startedAt = Int(s.turnStart?.timeIntervalSince1970 ?? 0)
        if let start = s.turnStart, let end = s.turnEnd {
            finishedAfter = Int(end.timeIntervalSince(start).rounded())
        } else {
            finishedAfter = 0
        }
        since = Int(s.phaseSince.timeIntervalSince1970)
        link = s.agent == .claude ? SessionStore.cloudLinks(s.remoteSession)?.web.absoluteString ?? "" : ""

        let steps = s.steps
        focus = s.currentIndex ?? steps.firstIndex { $0.status == .pending } ?? steps.count - 1
        firstStep = 0
        stepMarks = String(steps.map { step -> Character in
            switch step.status {
            case .completed: return "c"
            case .inProgress: return "i"
            case .pending: return "p"
            }
        })
        stepTitles = steps.map { Self.cut($0.title, to: Self.titleLength) }
    }

    private static func cut(_ title: String, to length: Int) -> String {
        title.count > length ? String(title.prefix(length - 1)) + "…" : title
    }

    /// Cuts long step titles short. Returns how many bytes that takes off, about.
    mutating func shortenTitles() -> Int {
        var saved = 0
        // A few characters over isn't worth it: the ellipsis takes three bytes itself.
        for i in stepTitles.indices where stepTitles[i].count > Self.shortTitleLength + 4 {
            let short = Self.cut(stepTitles[i], to: Self.shortTitleLength)
            saved += stepTitles[i].utf8.count - short.utf8.count
            stepTitles[i] = short
        }
        return saved
    }

    /// Leaves out one step: the earliest, up to the one before the step in flight, and after that
    /// the last. Returns how many bytes that takes off, about.
    mutating func dropFarthestStep() -> Int {
        guard !stepTitles.isEmpty else { return 0 }
        let title: String
        if firstStep < focus - 1 {
            title = stepTitles.removeFirst()
            stepMarks.removeFirst()
            firstStep += 1
        } else {
            title = stepTitles.removeLast()
            stepMarks.removeLast()
        }
        return title.utf8.count + 4  // its quotes, comma and mark
    }

    /// The sessions to list on the phone, most pressing first: those mid-turn or just finished,
    /// then the quiet ones, most recently busy first.
    @MainActor
    static func digest(of store: SessionStore, limit: Int = 8) -> (listed: [PhoneSession], more: Int) {
        let quiet = store.sessions.values.filter { $0.phase == .idle }.sorted { $0.updatedAt > $1.updatedAt }
        let all = store.ordered + quiet
        return (all.prefix(limit).map(PhoneSession.init), max(0, all.count - limit))
    }

    var json: [String: Any] {
        var json: [String: Any] = [
            "id": id, "a": agent.rawValue, "p": phase, "n": name, "h": headline, "d": detail,
            "t0": startedAt, "ps": since]
        if !folder.isEmpty { json["f"] = folder }
        if stepsTotal > 0 {
            json["sd"] = stepsDone
            json["st"] = stepsTotal
        }
        if finishedAfter > 0 { json["tf"] = finishedAfter }
        if !link.isEmpty { json["l"] = link }
        if !stepTitles.isEmpty {
            json["so"] = firstStep
            json["sk"] = stepMarks
            json["sn"] = stepTitles
        }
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
/// Each push also lists every session open on this Mac, which the phone's app reads from its
/// own Live Activity to show them all.
///
/// One thing comes back from the phone, if you have a relay (relay/): a short report, whenever
/// its app gets to run, of the code this Mac needs to start an activity there and of whether
/// one is showing. iOS replaces that code now and then, usually when the phone restarts, and
/// ends the activity with it. So this Mac wakes the app now and then to ask, and on its answer
/// takes the new code and puts the figure back, with nobody pairing again by hand.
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
    /// The phone has just said it shows nothing: put the figure back even with nobody at the Mac.
    private var phoneAsked = false
    /// When the phone's app was last woken to report.
    private var lastWake = Date.distantPast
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
    /// News from the other sessions, listed in the phone's app, goes out at most this often.
    static let listInterval: TimeInterval = 10
    /// How long "Done" stays in the island before the figure goes back to resting (or the activity ends).
    static let lingerAfterDone: TimeInterval = 120
    /// iOS ends an activity after eight hours; start a fresh one before that.
    static let maxLifetime: TimeInterval = 7.5 * 3600
    /// The phone's app is woken to report at most this often. Apple asks for no more than two
    /// or three silent pushes an hour, and iOS lets fewer through when it is saving power.
    static let wakeInterval: TimeInterval = 20 * 60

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
        DispatchQueue.main.async { [weak self] in
            self?.evaluate()
            self?.wakePhone()
        }
        let timer = Timer(timeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluate()
                self?.wakePhone()
            }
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

    /// Apple has refused the code the phone was paired with. iOS gives a phone a new one now and
    /// then (a restart of the phone is a usual moment). Nothing more is started there until the
    /// phone has sent the new one through the relay, or it has been paired again by hand.
    var needsPairingAgain: Bool { pairing?.refused ?? false }

    /// The phone's app reports back through the relay, so a new code arrives without pairing again.
    var hearsFromPhone: Bool { pairing?.secret != nil && Self.phoneInbox != nil }

    /// Where on the relay the phone's app posts its reports: `<relay>/p/<inbox>`. Nil without a
    /// relay (relay/setup.sh makes ~/.claude/clawd-relay/config.json).
    private static var phoneInbox: String? {
        guard let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.claude/clawd-relay/config.json"),
              let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let url = config["url"] as? String, url.hasPrefix("https://"),
              let topic = config["topic"] as? String, !topic.isEmpty else { return nil }
        return url + "/p/" + PhoneReport.inbox(topic: topic)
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
            let paired = "Paired with \(fresh.device). Clawd should appear in its Dynamic Island for a few seconds now."
            if fresh.secret == nil { return paired }
            return paired + (Self.phoneInbox != nil
                ? "\n\nWhen iOS gives the phone a new pairing code, as it does after a restart, the phone now sends it here through your relay by itself."
                : "\n\nWith a relay (relay/setup.sh), the phone would send its new pairing code here by itself after a restart. Without one, pair again when Clawd stops turning up.")
        } catch {
            forget()
            record("pairing failed: \(error)")
            return "Pairing didn't work. \(error)"
        }
    }

    /// Messages for the bridge, sent over the island's socket. Two are scripting hooks: `_PhonePair`
    /// pairs from the clipboard and writes the outcome to `path`; `_PhoneTest` plays the test
    /// session. `_PhoneReport` is the relay's helper handing on what the phone's app sent.
    func control(_ name: String, _ event: [String: Any]) {
        switch name {
        case "_PhoneReport":
            if let report = event["report"] as? String { took(report: report) }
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
        guard let started = launch(first, title: "Clawd Island", text: "Test from \(Self.machine).") else { return }
        scheduleFinish(after: 20)
        Task {
            do {
                try await started.value
                record("test started (\(agent.rawValue))")
                if pairing?.refused == true {
                    pairing?.refused = nil
                    save()
                    evaluate()
                }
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
                noteRefusal(error)
            }
        }
    }

    // MARK: Hearing from the phone (through the relay)

    /// What the phone's app sent: its code, and whether one of this Mac's activities is showing.
    /// Only one sealed with the pairing's secret, and newer than the last, is taken.
    private func took(report text: String) {
        guard var paired = pairing, let secret = paired.secret,
              let report = PhoneReport.open(text, secret: secret), report.at > (paired.heard ?? 0),
              !report.token.isEmpty, report.token.allSatisfy(\.isHexDigit) else { return }
        paired.heard = report.at
        if let wake = report.wake, !wake.isEmpty, wake.allSatisfy(\.isHexDigit) { paired.wake = wake }
        let fresh = report.token != paired.token
        if fresh {
            paired.token = report.token
            paired.refused = nil
        }
        pairing = paired
        save()
        if fresh {
            // iOS has given the phone a new code. Whatever it still shows was started with the
            // old one: end that, and start afresh with this.
            connect()
            record("the iPhone sent a new pairing code")
            startAfresh(endingOld: true)
        } else if report.shown == 0, live, resting, paired.refused != true,
                  report.at > liveSince.timeIntervalSince1970 + 30 {
            // The figure was resting there, as far as this Mac knew, and has gone: the phone was
            // restarted, or iOS ended the activity. (During a turn, one that was swiped away is
            // left alone; the next turn brings it back.)
            record("the iPhone shows nothing: starting afresh")
            startAfresh(endingOld: false)
        }
    }

    private func startAfresh(endingOld: Bool) {
        forget()
        leftover = endingOld
        restRetryAfter = .distantPast
        phoneAsked = true
        evaluate()
        phoneAsked = false
    }

    /// Wakes the phone's app to report, if it is time to (or `now`, when something has just
    /// gone wrong that its report could put right). Only while someone is at the Mac, like
    /// everything else that isn't news, and only if the report has a way back.
    private func wakePhone(now: Bool = false) {
        guard let client, let pairing, pairing.enabled, let token = pairing.wake, hearsFromPhone,
              now || (Self.someoneIsAround && Date().timeIntervalSince(lastWake) >= Self.wakeInterval) else { return }
        lastWake = Date()
        Task {
            do {
                try await client.wake(token)
            } catch {
                record("couldn't wake the iPhone's app: \(error)")
                // A push token Apple no longer knows is dropped; the app's next report brings the new one.
                if (error as? APNsError)?.isDeadToken == true, self.pairing?.wake == token {
                    self.pairing?.wake = nil
                    save()
                }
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
        guard client != nil, let pairing, pairing.enabled, pairing.channel != nil, pairing.refused != true else { return }
        let session = store.steady
        // The phone is following a turn (rather than resting, or showing nothing).
        let following = live && !resting

        if let s = session, s.isActive {
            finishWork?.cancel()
            finishWork = nil
            let state = phoneState(s)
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
                    push(phoneState(s))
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
        start(phoneState(s))
    }

    /// What the phone should show right now, if anything.
    private var picture: PhoneState? {
        if resting { return restingState }
        guard let s = store.steady, s.phase != .idle else { return nil }
        return phoneState(s)
    }

    private var restingState: PhoneState {
        listingSessions(.resting(store.figure ?? store.lastUsed, on: Self.machine))
    }

    /// The island's session, as the phone shows it.
    private func phoneState(_ s: Session) -> PhoneState {
        listingSessions(PhoneState(s))
    }

    /// `state`, with every session open on this Mac listed alongside for the phone's app.
    private func listingSessions(_ state: PhoneState) -> PhoneState {
        var state = state
        let digest = PhoneSession.digest(of: store)
        state.sessions = digest.listed
        state.moreSessions = digest.more
        return state
    }

    /// A turn worth following: a fresh activity for it, in place of whatever the phone showed.
    private func start(_ state: PhoneState) {
        let waiting = state.phase == "waiting"
        guard let started = launch(state, title: waiting ? "\(state.agent.name) needs you" : "\(state.agent.name) is working",
                                   text: "\(state.headline) · \(state.project)", sound: waiting) else { return }
        // Apple can take a start for a code the phone no longer has without saying so. The
        // phone's report, if it is due one, brings the new code.
        if Date().timeIntervalSince(lastWake) >= Self.wakeInterval { wakePhone(now: true) }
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
                noteRefusal(error)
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
        } else if Self.someoneIsAround || phoneAsked, Date() > restRetryAfter {
            startResting(state)
        }
    }

    private func startResting(_ state: PhoneState) {
        guard let started = launch(state, title: "Clawd Island", text: "Resting here until there's news. Tap to see your sessions.") else { return }
        Task {
            do {
                try await started.value
                record("resting (\(state.agent.rawValue))")
            } catch {
                record("rest failed: \(error)")
                forget()
                restRetryAfter = Date().addingTimeInterval(30 * 60)
                noteRefusal(error)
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

    /// A start Apple turned away because it no longer knows the phone's code is the last one
    /// tried: the menu says the phone needs pairing again, and the log says why.
    private func noteRefusal(_ error: Error) {
        guard let error = error as? APNsError, error.isDeadToken, pairing != nil, pairing?.refused != true else { return }
        pairing?.refused = true
        save()
        if hearsFromPhone, pairing?.wake != nil {
            record("Apple no longer takes this iPhone's pairing code. Asking its app for the new one.")
            wakePhone(now: true)
        } else {
            record("Apple no longer takes this iPhone's pairing code. Open Clawd Island on the iPhone, copy its pairing code, and choose Pair Again from Clipboard here.")
        }
    }

    /// Whether someone has used this Mac in the last quarter of an hour.
    private static var someoneIsAround: Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 15 * 60
    }

    /// "Needs you" and "done" go out at once; a new step in a few seconds, and news from the other
    /// sessions a few more; a new tool-call label waits its turn.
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
            } else if state.milestones != sent.milestones {
                // Another session has moved on. (One that needs you takes the island, so that goes at once.)
                wait = Self.listInterval - since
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
        let news = alert != nil || sent.map {
            state.stepsDone != $0.stepsDone || state.stepsTotal != $0.stepsTotal || state.milestones != $0.milestones
        } ?? false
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
        return payload(last) { ["timestamp": Int(now), "event": "end", "content-state": $0.json(beat: beat), "dismissal-date": Int(now)] }
    }

    /// Apple's push service turns away anything bigger.
    static let payloadLimit = 4096

    /// The push for `state`, made to fit: the list of sessions loses detail, and then sessions,
    /// until it does.
    private func payload(_ state: PhoneState, aps: (PhoneState) -> [String: Any]) -> Data? {
        var state = state
        while true {
            guard let data = try? JSONSerialization.data(withJSONObject: ["aps": aps(state)]) else { return nil }
            if data.count <= Self.payloadLimit || !state.shed(data.count - Self.payloadLimit) { return data }
        }
    }

    // MARK: Payloads

    private func send(_ state: PhoneState, priority: Int, alert: [String: Any]?) {
        guard let client else { return }
        beat += 1
        sent = state
        lastSend = Date()
        let now = Date().timeIntervalSince1970
        let beat = beat
        guard let body = payload(state, aps: { state in
            var aps: [String: Any] = [
                "timestamp": Int(now), "event": "update",
                "content-state": state.json(beat: beat),
            ]
            // If updates stop arriving mid-turn (Mac asleep, phone offline), the activity says so.
            // Resting, there's nothing to wait for.
            if !state.isResting { aps["stale-date"] = Int(now + 20 * 60) }
            if let alert { aps["alert"] = alert }
            return aps
        }) else { return }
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
        let beat = beat, channel = pairing?.channel ?? ""
        // Where the phone's app reports back, if it can (pairing code version 3) and there is a relay.
        var attributes = ["machine": Self.machine]
        if pairing?.secret != nil, let inbox = Self.phoneInbox { attributes["reply"] = inbox }
        return payload(state) { state in
            var aps: [String: Any] = [
                "timestamp": Int(now), "event": "start",
                "content-state": state.json(beat: beat),
                "attributes-type": "ClawdActivityAttributes",
                "attributes": attributes,
                "input-push-channel": channel,
                "alert": alert,
            ]
            if !state.isResting { aps["stale-date"] = Int(now + 20 * 60) }
            return aps
        } ?? Data()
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

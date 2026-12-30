import ActivityKit
import SwiftUI
import UIKit

/// Everything the Mac needs to reach this iPhone, and nothing else.
///
/// The Mac starts and updates the Live Activity by talking to Apple's push service
/// directly, so the phone only has to hand over one thing: its push-to-start token.
/// That travels as a pairing code on the clipboard (Universal Clipboard carries it to
/// the Mac), so the two never need to find each other on a network.
///
/// iOS replaces that token now and then, usually when the phone restarts. If the Mac has a
/// relay, it says where in each activity it starts, and from then on this app sends the new
/// token there itself (sealed with a secret from the pairing code), whenever it gets to run:
/// when you open it, and when the Mac wakes it with a silent push. Without a relay, the app
/// says the Mac needs pairing again.
@MainActor
final class Pairing: ObservableObject {
    /// One for the whole app: it has work to do when iOS starts the app in the background,
    /// with no screen to own it.
    static let shared = Pairing()

    @Published private(set) var startToken: String?
    @Published private(set) var activitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
    @Published private(set) var frequentUpdatesEnabled = ActivityAuthorizationInfo().frequentPushesEnabled
    @Published private(set) var copied = false
    @Published private(set) var previewing = false
    /// Why the preview couldn't start, in iOS's words.
    @Published private(set) var previewProblem: String?

    /// iOS has replaced this iPhone's code since the Mac last reached it, so the Mac is still
    /// pushing to the old one. Nothing travels from here to the Mac, so only pairing again hands
    /// the new code over. Stays set until the Mac turns up again.
    @Published private(set) var needsPairingAgain = UserDefaults.standard.bool(forKey: Saved.changed)
    /// The new code has gone to the relay, where the Mac picks it up: nothing to do by hand.
    @Published private(set) var sentNewCode = UserDefaults.standard.bool(forKey: Saved.sent)
    /// The Mac has said where it takes reports, so a new code reaches it without pairing again.
    @Published private(set) var reply = UserDefaults.standard.string(forKey: Saved.reply).flatMap(Pairing.replyAddress)

    /// The app's ordinary push token, which the Mac wakes it with.
    private var wakeToken = UserDefaults.standard.string(forKey: Saved.wake)
    /// Seals what this app reports to the Mac. Made once, and handed over in the pairing code.
    private let secret: String

    private enum Saved {
        static let token = "startToken"
        static let changed = "startTokenChanged"
        /// The activities already on the phone when the code changed: they say nothing about
        /// whether the Mac can still start one.
        static let before = "activitiesBeforeChange"
        static let sent = "startTokenSent"
        static let reply = "replyAddress"
        static let wake = "wakeToken"
        static let secret = "pairingSecret"
        static let told = "lastReport"
    }

    /// Whose figure the next preview shows. They take turns: Claude, Codex, Antigravity.
    @Published private(set) var previewAgent = ClawdActivityAttributes.ContentState.Agent.claude

    private var preview: Activity<ClawdActivityAttributes>?
    /// The machine named on the preview's activity, so it isn't taken for news from the Mac.
    static let previewName = "Preview"
    /// The machine named on a still shown for screenshots.
    static let stillName = "Still"
    /// Background time asked of iOS so the preview carries on once you've left the app to watch it.
    private var previewTime = UIBackgroundTaskIdentifier.invalid

    private init() {
        if let kept = UserDefaults.standard.string(forKey: Saved.secret) {
            secret = kept
        } else {
            secret = PhoneReport.newSecret()
            UserDefaults.standard.set(secret, forKey: Saved.secret)
        }
        // A preview that was cut short (the app was closed mid-way) would otherwise linger for hours.
        Task {
            for activity in Activity<ClawdActivityAttributes>.activities where activity.attributes.machine == Self.previewName {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        // iOS hands the code over shortly after the first launch that follows an install or a
        // restart of the phone, and again whenever it replaces it, but not at every launch. So
        // the last one is kept, and the pairing code is there each time the app is opened.
        startToken = UserDefaults.standard.string(forKey: Saved.token)
        if let token = Activity<ClawdActivityAttributes>.pushToStartToken { took(token) }
        Task { [weak self] in
            for await token in Activity<ClawdActivityAttributes>.pushToStartTokenUpdates {
                self?.took(token)
            }
        }
        // An activity the Mac starts from now on shows that it can reach this iPhone.
        for activity in Activity<ClawdActivityAttributes>.activities { heard(activity) }
        Task { [weak self] in
            for await activity in Activity<ClawdActivityAttributes>.activityUpdates {
                self?.heard(activity)
            }
        }
        #if DEBUG
        // For screenshots: `-previewPairAgain YES` shows the notice, and `-previewPairAgain sent`
        // the one for a code that has gone to the Mac by itself.
        if let preview = UserDefaults.standard.string(forKey: "previewPairAgain") {
            needsPairingAgain = true
            sentNewCode = preview == "sent"
        }
        #endif
        Task { [weak self] in
            for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
                self?.activitiesEnabled = enabled
            }
        }
        Task { [weak self] in
            for await enabled in ActivityAuthorizationInfo().frequentPushEnablementUpdates {
                self?.frequentUpdatesEnabled = enabled
            }
        }
    }

    /// A code from iOS. A different one from the last means the Mac, if it was paired, now
    /// holds one that Apple's push service no longer takes.
    private func took(_ data: Data) {
        let token = data.map { String(format: "%02x", $0) }.joined()
        guard token != startToken else { return }
        let replaced = startToken != nil
        startToken = token
        let defaults = UserDefaults.standard
        defaults.set(token, forKey: Saved.token)
        // The first code this app has seen replaces nothing, and before the Mac has ever been
        // heard from there is no pairing to go out of date.
        guard replaced, defaults.data(forKey: MacFeed.saved) != nil else { return }
        defaults.set(Activity<ClawdActivityAttributes>.activities.map(\.id), forKey: Saved.before)
        defaults.set(true, forKey: Saved.changed)
        defaults.removeObject(forKey: Saved.sent)
        needsPairingAgain = true
        sentNewCode = false
        Task { await tellMac() }
    }

    /// The app's ordinary push token, from iOS at launch.
    func tookWake(_ data: Data) {
        let token = data.map { String(format: "%02x", $0) }.joined()
        guard token != wakeToken else { return }
        wakeToken = token
        UserDefaults.standard.set(token, forKey: Saved.wake)
        Task { await tellMac() }
    }

    /// An activity from the Mac that wasn't here when the code changed: the Mac reached this
    /// iPhone after all (it was paired again, or Apple still takes the old code).
    private func heard(_ activity: Activity<ClawdActivityAttributes>) {
        let defaults = UserDefaults.standard
        guard ![Self.previewName, Self.stillName].contains(activity.attributes.machine) else { return }
        // Each activity says where the Mac takes reports, if it has a relay.
        if let address = activity.attributes.reply, address != reply, Self.replyAddress(address) != nil {
            reply = address
            defaults.set(address, forKey: Saved.reply)
            Task { await tellMac() }
        }
        guard defaults.bool(forKey: Saved.changed),
              !(defaults.stringArray(forKey: Saved.before) ?? []).contains(activity.id) else { return }
        defaults.removeObject(forKey: Saved.changed)
        defaults.removeObject(forKey: Saved.before)
        defaults.removeObject(forKey: Saved.sent)
        needsPairingAgain = false
        sentNewCode = false
    }

    // MARK: Reporting to the Mac

    /// Only an https address on a relay's phone inbox (`/p/<64 hex digits>`) is ever posted to.
    nonisolated private static func replyAddress(_ text: String) -> String? {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil, url.query == nil,
              url.fragment == nil, url.user == nil else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].isEmpty, parts[1] == "p", parts[2].count == 64,
              parts[2].allSatisfy(\.isHexDigit) else { return nil }
        return text
    }

    /// What the Mac was last told, and when it reached the relay.
    private struct Told: Codable {
        var token: String
        var wake: String?
        var shown: Int
        var at: Double
    }

    private var telling = false

    /// Tells the Mac this iPhone's code and whether its activity is showing, through the relay,
    /// when there is something it may not know: a new code, or nothing showing. Otherwise only
    /// a few times a day.
    func tellMac() async {
        guard !telling, let reply, let url = URL(string: reply), let token = startToken else { return }
        let shown = Activity<ClawdActivityAttributes>.activities.filter {
            ![Self.previewName, Self.stillName].contains($0.attributes.machine)
                && ($0.activityState == .active || $0.activityState == .stale)
        }.count
        let now = Date().timeIntervalSince1970
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Saved.told), let last = try? JSONDecoder().decode(Told.self, from: data),
           last.token == token, last.wake == wakeToken {
            // Nothing new. With nothing showing, the Mac may want to put the figure back: say so,
            // though not over and over.
            let quiet = now - last.at
            if shown > 0 ? quiet < 6 * 3600 : quiet < 60 { return }
        }
        let report = PhoneReport(token: token, wake: wakeToken, shown: shown, at: now)
        guard let body = report.sealed(with: secret) else { return }
        telling = true
        defer { telling = false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.timeoutInterval = 10
        request.setValue("text/plain", forHTTPHeaderField: "content-type")
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        if let data = try? JSONEncoder().encode(Told(token: token, wake: wakeToken, shown: shown, at: now)) {
            defaults.set(data, forKey: Saved.told)
        }
        if needsPairingAgain, token == startToken {
            sentNewCode = true
            defaults.set(true, forKey: Saved.sent)
        }
    }

    /// The Mac has woken the app with a silent push, to ask. After a restart of the phone iOS
    /// issues the new code a moment into the launch, so give it that moment first.
    func answerMac() async {
        try? await Task.sleep(for: .seconds(4))
        await tellMac()
    }

    /// `clawd-island:` followed by base64 JSON: the token plus which app and push
    /// environment it belongs to, read from this build so nothing is typed by hand.
    /// Version 2 tells the Mac this app can show the figure resting between turns. Version 3
    /// adds the secret that seals this app's reports to the Mac, and the token that wakes it.
    var pairingCode: String? {
        guard let startToken else { return nil }
        let info = Bundle.main.infoDictionary ?? [:]
        var payload: [String: Any] = [
            "v": 3,
            "token": startToken,
            "bundle": Bundle.main.bundleIdentifier ?? "",
            "team": info["ClawdTeamID"] as? String ?? "",
            "environment": info["ClawdAPNsEnvironment"] as? String ?? "development",
            "device": UIDevice.current.name,
            "secret": secret,
        ]
        if let wakeToken { payload["wake"] = wakeToken }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return nil }
        return "clawd-island:" + data.base64EncodedString()
    }

    func copyPairingCode() {
        guard let code = pairingCode else { return }
        UIPasteboard.general.string = code
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            copied = false
        }
    }

    // MARK: Preview

    /// Runs a short pretend session in the island, driven from the app itself, so you can
    /// see how Clawd (or, on the next plays, Codex's and Antigravity's figures) looks without
    /// the Mac, ending with the figure resting as it does between turns. Leave the app (swipe
    /// up) to watch the island: the app asks iOS for the half-minute or so it is allowed to keep
    /// running in the background, and the preview fits in it.
    func runPreview() {
        guard !previewing, activitiesEnabled else { return }
        previewing = true
        previewProblem = nil
        previewTime = UIApplication.shared.beginBackgroundTask(withName: "Preview") { [weak self] in
            MainActor.assumeIsolated { self?.releasePreviewTime() }
        }
        let start = Date().timeIntervalSince1970
        let agent = previewAgent
        switch agent {
        case .claude: previewAgent = .codex
        case .codex: previewAgent = .antigravity
        case .antigravity: previewAgent = .claude
        }
        func state(_ phase: String, _ headline: String, _ detail: String, done: Int, beat: Int, took: Double = 0) -> ClawdActivityAttributes.ContentState {
            .init(phase: phase, headline: headline, detail: detail, project: "my-app",
                  stepsDone: done, stepsTotal: 3, startedAt: start, finishedAfter: took, beat: beat, agent: agent.rawValue)
        }
        let script: [(seconds: Double, state: ClawdActivityAttributes.ContentState)] = [
            (3, state("working", "Reproduce the failing test", "Running the test suite", done: 0, beat: 1)),
            (3, state("working", "Fix the date parser", "Editing DateParser.swift", done: 1, beat: 2)),
            (4, state("waiting", "Needs your permission", "Run the full test suite", done: 1, beat: 3)),
            (3, state("working", "Run the full suite", "Running the test suite", done: 2, beat: 4)),
            (4, state("done", "Done", "Finished in 17s · 9 tool calls", done: 3, beat: 5, took: 17)),
            (5, ClawdActivityAttributes.ContentState(phase: "resting", headline: "All quiet", detail: "Tap to see your sessions", project: "Your Mac",
                                                     stepsDone: 0, stepsTotal: 0, startedAt: 0, finishedAfter: 0, beat: 6,
                                                     agent: agent.rawValue)),
        ]

        Task {
            defer {
                previewing = false
                releasePreviewTime()
            }
            do {
                let first = state("thinking", "Thinking…", "my-app", done: 0, beat: 0)
                let activity = try Activity.request(
                    attributes: ClawdActivityAttributes(machine: Self.previewName),
                    content: .init(state: first, staleDate: nil),
                    pushType: nil)
                preview = activity
                try? await Task.sleep(for: .seconds(2))
                for step in script {
                    await activity.update(.init(state: step.state, staleDate: nil))
                    try? await Task.sleep(for: .seconds(step.seconds))
                }
                await activity.end(nil, dismissalPolicy: .immediate)
            } catch {
                // Live Activities are switched off, or too many are already running.
                previewProblem = error.localizedDescription
            }
            preview = nil
        }
    }

    #if DEBUG
    /// One still of the activity, in place of any shown before, for screenshots. It stays until
    /// the next one: nothing has to keep running in the background.
    func showStill(_ phase: String, agent: String, sessions: Int = 5) async {
        for activity in Activity<ClawdActivityAttributes>.activities where activity.attributes.machine == Self.stillName {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let resting = phase == "resting"
        let now = Date().timeIntervalSince1970
        let state = ClawdActivityAttributes.ContentState(
            phase: phase, headline: resting ? "All quiet" : "Fix the date parser",
            detail: resting ? "Tap to see your sessions" : "Editing DateParser.swift",
            project: resting ? "Your Mac" : "my-app", stepsDone: resting ? 0 : 1, stepsTotal: resting ? 0 : 3,
            startedAt: resting ? 0 : now - 42, finishedAfter: 0, beat: 1,
            link: "https://claude.ai/code", agent: agent,
            sessions: Array(Self.sampleSessions(now: now).prefix(sessions)), sentAt: now - 6)
        do {
            _ = try Activity.request(attributes: ClawdActivityAttributes(machine: Self.stillName),
                                     content: .init(state: state, staleDate: nil), pushType: nil)
        } catch {
            previewProblem = error.localizedDescription
        }
    }
    /// Five sessions in every state, for screenshots of the Sessions screen.
    static func sampleSessions(now: Double) -> [SessionSummary] {
        [
            SessionSummary(id: "a1", agent: "claude", phase: "working", name: "Fix the date parser", folder: "my-app",
                           headline: "Handle time zones in the parser", detail: "Editing DateParser.swift",
                           stepsDone: 4, stepsTotal: 12, startedAt: now - 222, since: now - 20,
                           link: "https://claude.ai/code/session_01SampleSession", firstStep: 0, stepMarks: "ccccippppppp",
                           stepTitles: ["Find where dates are parsed", "Reproduce the failing test",
                                        "List the formats the API sends", "Write tests for each of them",
                                        "Handle time zones in the parser", "Handle dates with no year",
                                        "Fall back to the old parser for anything it can’t read, and log it",
                                        "Run the full test suite", "Measure how long parsing takes now",
                                        "Update the docs", "Update the changelog", "Open a pull request"]),
            SessionSummary(id: "b2", agent: "codex", phase: "waiting", name: "api-server",
                           headline: "Approve: run the database migration", detail: "npm run migrate",
                           startedAt: now - 400, since: now - 95),
            SessionSummary(id: "c3", agent: "antigravity", phase: "working", name: "Landing page refresh", folder: "website",
                           headline: "Tightening the hero layout", detail: "12 tool calls so far",
                           startedAt: now - 61, since: now - 4),
            SessionSummary(id: "d4", agent: "claude", phase: "done", name: "Write the release notes", folder: "docs",
                           headline: "Done", detail: "Finished in 4m 10s · 23 tool calls",
                           stepsDone: 3, stepsTotal: 3, startedAt: now - 900, finishedAfter: 250, since: now - 650,
                           firstStep: 0, stepMarks: "ccc", stepTitles: ["Collect the merged changes", "Draft the notes", "Check the links"]),
            SessionSummary(id: "e5", agent: "claude", phase: "idle", name: "clawd-island", headline: "Idle", detail: "clawd-island",
                           since: now - 3 * 3600 - 600),
        ]
    }
    #endif

    private func releasePreviewTime() {
        guard previewTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(previewTime)
        previewTime = .invalid
    }
}

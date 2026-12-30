import Foundation

/// One session open on the Mac, as listed in each push for the app's Sessions screen. The keys
/// are short because a push carries at most 4 KB — keep them in step with `PhoneSession` in the
/// Mac app (Sources/PhoneBridge.swift).
///
/// Decoding never fails: a field that is missing or not understood takes a plain default. One
/// bad field would otherwise lose the whole update, and with it what the island shows.
struct SessionSummary: Codable, Hashable, Identifiable {
    /// The end of the session's id on the Mac.
    var id: String
    /// "claude", "codex" or "antigravity".
    var agent: String
    /// "thinking", "working", "waiting", "done" or "idle" (open, between turns).
    var phase: String
    /// The session's title, or its folder until it has one.
    var name: String
    /// The folder, when the name is a title.
    var folder: String?
    /// The step in flight, what the agent is doing, or what it needs from you.
    var headline: String
    var detail: String
    var stepsDone: Int
    var stepsTotal: Int
    /// When the turn began, in Unix seconds (0 if unknown).
    var startedAt: Double
    /// How long the turn took, in seconds, once it has finished.
    var finishedAfter: Double
    /// When the session took up its phase, in Unix seconds.
    var since: Double
    /// The session on claude.ai, for one in Claude's cloud.
    var link: String?
    /// The plan: each step's mark (c done, i in progress, p to do) and title. All of it, unless the
    /// push had no room (or came from an older Mac, which sent six steps at most). Then it is a
    /// stretch around the step in flight, and `firstStep` the number of the first one (from 0).
    var firstStep: Int
    var stepMarks: String
    var stepTitles: [String]

    enum CodingKeys: String, CodingKey {
        case id, agent = "a", phase = "p", name = "n", folder = "f", headline = "h", detail = "d"
        case stepsDone = "sd", stepsTotal = "st", startedAt = "t0", finishedAfter = "tf", since = "ps"
        case link = "l", firstStep = "so", stepMarks = "sk", stepTitles = "sn"
    }

    init(id: String, agent: String, phase: String, name: String, folder: String? = nil,
         headline: String, detail: String, stepsDone: Int = 0, stepsTotal: Int = 0,
         startedAt: Double = 0, finishedAfter: Double = 0, since: Double = 0, link: String? = nil,
         firstStep: Int = 0, stepMarks: String = "", stepTitles: [String] = []) {
        self.id = id
        self.agent = agent
        self.phase = phase
        self.name = name
        self.folder = folder
        self.headline = headline
        self.detail = detail
        self.stepsDone = stepsDone
        self.stepsTotal = stepsTotal
        self.startedAt = startedAt
        self.finishedAfter = finishedAfter
        self.since = since
        self.link = link
        self.firstStep = firstStep
        self.stepMarks = stepMarks
        self.stepTitles = stepTitles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { try? c.decodeIfPresent(String.self, forKey: key) }
        func number(_ key: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? 0 }
        id = text(.id) ?? UUID().uuidString
        agent = text(.agent) ?? "claude"
        phase = text(.phase) ?? "idle"
        name = text(.name) ?? ""
        folder = text(.folder)
        headline = text(.headline) ?? ""
        detail = text(.detail) ?? ""
        stepsDone = Int(number(.stepsDone))
        stepsTotal = Int(number(.stepsTotal))
        startedAt = number(.startedAt)
        finishedAfter = number(.finishedAfter)
        since = number(.since)
        link = text(.link)
        firstStep = Int(number(.firstStep))
        stepMarks = text(.stepMarks) ?? ""
        stepTitles = (try? c.decodeIfPresent([String].self, forKey: .stepTitles)) ?? []
    }
}

extension SessionSummary {
    typealias Agent = ClawdActivityAttributes.ContentState.Agent

    var who: Agent { Agent(rawValue: agent) ?? .claude }

    var isIdle: Bool { phase == "idle" }
    var needsYou: Bool { phase == "waiting" }
    var isBusy: Bool { phase == "thinking" || phase == "working" }
    var isDone: Bool { phase == "done" }

    /// The session as the Live Activity's figures and status glyphs understand it: open but
    /// between turns, its figure rests.
    func figureState(beat: Int) -> ClawdActivityAttributes.ContentState {
        .init(phase: isIdle ? "resting" : phase, headline: headline, detail: detail, project: folder ?? name,
              stepsDone: stepsDone, stepsTotal: stepsTotal, startedAt: startedAt, finishedAfter: finishedAfter,
              beat: beat, link: link, agent: agent)
    }

    var startDate: Date? { startedAt > 0 ? Date(timeIntervalSince1970: startedAt) : nil }
    var sinceDate: Date? { since > 0 ? Date(timeIntervalSince1970: since) : nil }
    var finishDate: Date? { startDate.map { $0.addingTimeInterval(finishedAfter) } }

    /// 0…1 across the plan, counting the step in flight as half done. Nil without a plan.
    var progress: Double? { figureState(beat: 0).progress }

    /// The steps listed, numbered from 1 across the whole plan.
    var steps: [(number: Int, mark: Character, title: String)] {
        zip(stepMarks, stepTitles).enumerated().map {
            (number: firstStep + $0.offset + 1, mark: $0.element.0, title: $0.element.1)
        }
    }

    /// Where "Open in Claude" on its card goes: the session on claude.ai, if it's in Claude's cloud.
    var sessionURL: URL? {
        guard let link, let url = URL(string: link), ClawdActivityAttributes.ContentState.isSessionLink(url) else { return nil }
        return url
    }

    /// The most pressing first: needing you (longest waiting first), then at work (in the order
    /// they started, so cards don't trade places with every tool call), then finished (most
    /// recent first), then open but quiet.
    static func pressingFirst(_ a: SessionSummary, _ b: SessionSummary) -> Bool {
        func rank(_ s: SessionSummary) -> Int {
            s.needsYou ? 0 : s.isBusy ? 1 : s.isDone ? 2 : 3
        }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        switch rank(a) {
        case 0: return (a.since, a.id) < (b.since, b.id)
        case 1: return (a.startedAt, a.id) < (b.startedAt, b.id)
        case 2: return (a.startedAt + a.finishedAfter, a.id) > (b.startedAt + b.finishedAfter, b.id)
        default: return (a.since, a.id) > (b.since, b.id)
        }
    }
}

extension ClawdActivityAttributes.ContentState {
    /// How many sessions are open on the Mac. 0 from an older Mac, which doesn't say.
    var openSessions: Int { (sessions?.count ?? 0) + (moreSessions ?? 0) }

    /// "3 sessions · 1 needs you": said in the island and on the Lock Screen when more than one
    /// session is open, with a way into the app's list. Nil with one or none, or from an older Mac.
    var sessionsLine: String? {
        guard let sessions else { return nil }
        let count = openSessions
        guard count > 1 else { return nil }
        let waiting = sessions.filter(\.needsYou).count
        let busy = sessions.filter(\.isBusy).count
        var line = "\(count) sessions"
        if waiting > 0 {
            line += " · \(waiting) need\(waiting == 1 ? "s" : "") you"
        } else if busy > 0 {
            line += " · \(busy) working"
        }
        return line
    }

    /// Opens the app, whose first screen is the list of sessions.
    static let sessionsURL = URL(string: "\(scheme)://sessions")!
}

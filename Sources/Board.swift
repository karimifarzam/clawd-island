import Foundation

/// Every agent, sorted by what it wants from you, and within that in the order you've put them in.
/// The Agents window and its page in the browser both draw this, so they always say the same.
struct Board: Equatable {
    enum Group: String, CaseIterable {
        case needsYou, working, finished, quiet

        var title: String {
            switch self {
            case .needsYou: return "Needs you"
            case .working: return "Working"
            case .finished: return "Finished"
            case .quiet: return "Quiet"
            }
        }
    }

    struct Entry: Identifiable, Equatable {
        let id: String
        let agent: Agent
        let group: Group
        let mood: Mood
        let name: String
        /// The folder it works in, unless that is already its name.
        let folder: String
        let isCloud: Bool
        /// What it's doing, what it needs from you, or how it went.
        let line: String
        /// The question it asks, or what it wants permission for.
        let detail: String
        let steps: [PlanStep]
        /// What it did before what it's doing now, newest first.
        let recent: [String]
        let toolCount: Int
        let turnStart: Date?
        let turnEnd: Date?
        /// When it took up its phase.
        let since: Date
        /// The app it opens in.
        let destination: String

        var completed: Int { steps.filter { $0.status == .completed }.count }
        var current: Int? { steps.firstIndex { $0.status == .inProgress } }

        /// The step the figure stands on: the one in flight, or else the next to do. With all of
        /// them done, the last.
        var standing: Int { current ?? steps.firstIndex { $0.status == .pending } ?? max(0, steps.count - 1) }

        var place: String {
            let host = isCloud ? "Cloud" : "This Mac"
            return folder.isEmpty ? host : folder
        }

        /// Under the track: the step it is on, or how much it has done without a plan.
        var caption: String {
            if !steps.isEmpty {
                return completed == steps.count ? "Every step done" : steps[standing].title
            }
            return toolCount > 0 ? "\(toolCount) tool call\(toolCount == 1 ? "" : "s")\(group == .working ? " so far" : "")" : ""
        }

        var count: String { steps.isEmpty ? "" : "\(completed) of \(steps.count)" }

        /// How long it has been waiting, working, finished or quiet.
        func clock(at now: Date) -> String {
            switch group {
            case .needsYou: return "Waiting \(Self.brief(now.timeIntervalSince(since)))"
            case .working: return turnStart.map { Session.format(now.timeIntervalSince($0)) } ?? ""
            case .finished: return Self.ago(now.timeIntervalSince(turnEnd ?? since))
            case .quiet: return ""
            }
        }

        static func brief(_ seconds: TimeInterval) -> String {
            let s = max(0, Int(seconds))
            return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : s < 86400 ? "\(s / 3600)h" : "\(s / 86400)d"
        }

        static func ago(_ seconds: TimeInterval) -> String { seconds < 60 ? "Just now" : "\(brief(seconds)) ago" }
    }

    var entries: [Entry]

    func entries(in group: Group) -> [Entry] { entries.filter { $0.group == group } }

    /// The answer to "does anyone need me?", in one line.
    var headline: String {
        let waiting = entries(in: .needsYou), working = entries(in: .working).count, finished = entries(in: .finished).count
        if waiting.count == 1 { return "“\(waiting[0].name)” needs you" }
        if waiting.count > 1 { return "\(Self.count(waiting.count)) agents need you" }
        if working > 0 { return "\(Self.count(working)) agent\(working == 1 ? "" : "s") at work" }
        if finished > 0 { return "All done" }
        return entries.isEmpty ? "No agents yet" : "All quiet"
    }

    /// The rest of the picture, without repeating the headline.
    var subline: String {
        let waiting = entries(in: .needsYou).count, working = entries(in: .working).count
        let finished = entries(in: .finished).count, quiet = entries(in: .quiet).count
        var parts: [String] = []
        if waiting > 0, working > 0 { parts.append("\(working) working") }
        if finished > 0 { parts.append("\(finished) finished") }
        if parts.isEmpty, waiting == 0, working > 0 { return "Nobody needs you right now." }
        if parts.isEmpty, quiet > 0, waiting == 0 { return "\(quiet) open, waiting for something to do." }
        return parts.joined(separator: ", ")
    }

    private static func count(_ n: Int) -> String {
        let words = ["", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        return n < words.count ? words[n] : "\(n)"
    }

    /// With this agent somewhere else in its group, as while you drag it.
    mutating func move(_ id: String, to index: Int) {
        guard let from = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: from)
        let first = entries.firstIndex { $0.group == entry.group } ?? from
        entries.insert(entry, at: first + min(max(0, index), entries(in: entry.group).count))
    }

    @MainActor
    init(_ store: SessionStore, now: Date = Date()) {
        let places = Dictionary(store.order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        entries = (store.sessions.values.map { Entry($0, hooked: true, now: now) }
                   + store.found.values.filter { store.sessions[$0.id] == nil }.map { Entry($0, hooked: false, now: now) }).sorted { a, b in
            let rank = Group.allCases.firstIndex(of: a.group)!, other = Group.allCases.firstIndex(of: b.group)!
            if rank != other { return rank < other }
            // Those you've put somewhere stay there. Any others come after them.
            let place = places[a.id] ?? .max, next = places[b.id] ?? .max
            if place != next { return place < next }
            switch a.group {
            // Whoever has waited longest comes first.
            case .needsYou: return (a.since, a.id) < (b.since, b.id)
            // In the order they started, so rows don't trade places with every tool call.
            case .working: return Self.startedFirst(a, b)
            case .finished: return (a.turnEnd ?? a.since, a.id) > (b.turnEnd ?? b.since, b.id)
            case .quiet: return (a.since, a.id) > (b.since, b.id)
            }
        }
    }

    fileprivate static func startedFirst(_ a: Entry, _ b: Entry) -> Bool {
        (a.turnStart ?? a.since, a.id) < (b.turnStart ?? b.since, b.id)
    }
}

extension SessionStore {
    /// Keeps the agents of one group in this order from now on, in whatever group they come to be.
    func arrange(_ wanted: [String]) {
        let board = Board(self)
        let present = Set(board.entries.map(\.id))
        var seen: Set<String> = []
        let ids = wanted.filter { present.contains($0) && seen.insert($0).inserted }

        var order = self.order
        // Whoever needs you has only stepped forward from among those at work, and goes back to
        // the place it had there. So when those are put in order, that place is noted too.
        let active = (board.entries(in: .needsYou) + board.entries(in: .working)).sorted(by: Board.startedFirst).map(\.id)
        for id in (active.contains(where: seen.contains) ? active : []) + ids where !order.contains(id) { order.append(id) }

        // They trade places among themselves, and everyone else keeps theirs.
        let places = order.indices.filter { seen.contains(order[$0]) }
        for (place, id) in zip(places, ids) { order[place] = id }
        if order.count > 500 { order.removeAll { !present.contains($0) } }
        self.order = order
    }
}

extension Board.Entry {
    /// `hooked` is false for a session known only from its agent's own records, which don't say what
    /// it is doing: it gets its name, its place and its clock, and no made-up detail.
    @MainActor
    init(_ s: Session, hooked: Bool, now: Date) {
        id = s.id
        agent = s.agent
        name = s.name
        folder = s.title.isEmpty || s.project == s.agent.name ? "" : s.project
        isCloud = s.isCloud
        toolCount = s.toolCount
        turnStart = s.turnStart
        turnEnd = s.turnEnd
        since = s.phaseSince
        destination = SessionStore.destination(of: s)
        // While it works, the newest is what it's doing now, which `line` says.
        recent = hooked && (s.isBusy || s.phase == .waiting) ? (s.recent ?? []).reversed().filter { $0 != s.activity } : []

        switch s.phase {
        case .waiting:
            group = .needsYou
            mood = .waiting
            line = s.waitingReason.isEmpty ? "Needs you" : s.waitingReason
            // Without a question or a command to show, the island falls back on the folder's name.
            detail = s.activity == s.project ? "" : s.activity
            steps = s.steps
        case .thinking, .working:
            group = .working
            mood = s.phase == .thinking ? .thinking : .working
            line = hooked ? s.activityLine : ""
            detail = ""
            steps = s.steps
        case .done, .idle:
            detail = ""
            if s.unseen == true {
                group = .finished
                mood = s.phase == .done && now.timeIntervalSince(s.phaseSince) < SessionStore.celebration ? .happy : .resting
                if let start = s.turnStart, let end = s.turnEnd {
                    line = "Finished in \(Session.format(end.timeIntervalSince(start)))"
                } else {
                    line = ""
                }
                steps = s.steps
            } else {
                group = .quiet
                mood = .sleeping
                line = ""
                steps = []
            }
        }
    }

    /// For the page. `mood` picks the figure's animation, as it does in the window.
    var json: [String: Any] {
        func seconds(_ date: Date?) -> Any { date.map { $0.timeIntervalSince1970 as Any } ?? NSNull() }
        return [
            "id": id, "agent": agent.rawValue, "group": group.rawValue, "mood": "\(mood)", "name": name,
            "place": place, "cloud": isCloud, "line": line, "detail": detail, "caption": caption, "count": count,
            "standing": standing, "destination": destination,
            "recent": recent, "steps": steps.map { ["title": $0.title, "status": $0.status.rawValue] },
            "start": seconds(turnStart), "end": seconds(turnEnd), "since": since.timeIntervalSince1970,
        ]
    }
}

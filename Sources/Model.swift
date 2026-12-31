import AppKit
import Combine
import SwiftUI

// MARK: - Session state

/// Which coding agent a session belongs to. Each has its own figure on the island: Clawd for
/// Claude Code, your own pet for Codex, Gemini's sparkle for Antigravity.
enum Agent: String, Codable {
    case claude, codex, antigravity

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    /// Where a click on the resting island takes you when this agent's figure is in it.
    var home: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }
}

/// What a session is doing. Higher raw values win the island when several sessions are live.
enum Phase: Int, Codable {
    case idle = 0, done, thinking, working, waiting
}

enum StepStatus: String, Codable {
    case pending, inProgress, completed
}

struct PlanStep: Identifiable, Equatable, Codable {
    let id = UUID()
    var title: String
    var status: StepStatus
    var taskID: String? = nil

    private enum CodingKeys: String, CodingKey { case title, status, taskID }  // `id` is this run's own
}

struct Session: Identifiable, Equatable, Codable {
    let id: String
    var agent: Agent = .claude
    var cwd = ""
    /// The session's own title, read from its transcript once Claude has named it.
    var title = ""
    var transcript = ""
    /// Where the session runs, as reported by the hook: the desktop app's id for it
    /// ("local_…"), how Claude Code was started, and the terminal it is in, if any.
    var hostSession = ""
    var entrypoint = ""
    var terminal = ""
    /// For a session in Claude's cloud, its id there ("cse_…" or "session_…"), as the cloud
    /// relay reports it.
    var remoteSession = ""
    var phase: Phase = .idle
    var phaseSince = Date()
    var activity = ""
    /// What the agent says it is busy with, when it says (Antigravity does, between tool calls).
    var focus = ""
    /// Antigravity's run has paused while a command it started carries on in the background.
    var awaitingBackground = false
    var waitingReason = ""
    var steps: [PlanStep] = []
    var taskCounter = 0
    var turnStart: Date? = nil
    var turnEnd: Date? = nil
    var updatedAt = Date()
    var toolCount = 0
    var seq = 0
    /// A turn has finished and you haven't been to see it: it stays under Finished in the Agents
    /// window until you open the session, clear it, or give it something else to do.
    /// (Optional, so that a list saved by an older version can still be read.)
    var unseen: Bool? = nil
    /// What it has done lately, newest last. (Optional for the same reason.)
    var recent: [String]? = nil

    /// Runs somewhere other than this Mac.
    var isCloud: Bool { entrypoint == "cloud" }

    /// Kept only because its result hasn't been looked at. The Agents window lists it; the island
    /// and the phone let go of a session once it has been quiet for `quietLimit`.
    var isKeptForReview: Bool {
        unseen == true && phase == .idle && Date().timeIntervalSince(updatedAt) > quietLimit
    }

    /// How long a quiet session is held on to. Antigravity says nothing when a conversation is
    /// closed, so its sessions are let go of sooner.
    var quietLimit: TimeInterval { agent == .antigravity ? 3600 : 6 * 3600 }

    mutating func setPhase(_ new: Phase) {
        guard new != phase else { return }
        phase = new
        phaseSince = Date()
    }

    var project: String {
        // "/" is where another program starts an agent, not a project.
        if cwd.isEmpty || cwd == "/" || cwd.contains("/scratch-workspaces/") { return agent.name }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? agent.name : name
    }

    /// What to call this session: its title once it has one, otherwise its folder.
    var name: String { title.isEmpty ? project : title }

    var total: Int { steps.count }
    var completed: Int { steps.filter { $0.status == .completed }.count }
    var currentIndex: Int? { steps.firstIndex { $0.status == .inProgress } }

    /// 0…1 across the plan, counting the step in flight as half done. Nil when there is no plan.
    var progress: Double? {
        guard total > 0 else { return nil }
        let inFlight = currentIndex == nil ? 0.0 : 0.5
        return min(1, (Double(completed) + inFlight) / Double(total))
    }

    var stepNumber: Int { min(completed + 1, max(total, 1)) }

    var isActive: Bool { phase == .thinking || phase == .working || phase == .waiting }
    var isBusy: Bool { phase == .thinking || phase == .working }

    var activityLine: String { activity.isEmpty ? (focus.isEmpty ? "Thinking…" : focus) : activity }
    var toolLine: String { toolCount > 0 ? "\(toolCount) tool call\(toolCount == 1 ? "" : "s") so far" : project }

    var headline: String {
        switch phase {
        case .waiting: return waitingReason.isEmpty ? "Needs you" : waitingReason
        case .done: return "Done"
        case .idle: return "Idle"
        case .thinking, .working:
            if let i = currentIndex { return steps[i].title }
            return activityLine
        }
    }

    var subline: String {
        switch phase {
        case .waiting:
            return activity.isEmpty ? project : activity
        case .done:
            var parts: [String] = []
            if let start = turnStart, let end = turnEnd {
                parts.append("Finished in \(Session.format(end.timeIntervalSince(start)))")
            }
            if toolCount > 0 { parts.append("\(toolCount) tool call\(toolCount == 1 ? "" : "s")") }
            return parts.isEmpty ? project : parts.joined(separator: " · ")
        case .idle:
            return project
        case .thinking, .working:
            return currentIndex != nil ? activityLine : toolLine
        }
    }

    static func format(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval.rounded()))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }
}

// MARK: - The sessions

/// Every Claude Code, Codex and Antigravity session this Mac is running, kept up to date from
/// hook events. There is one store; each display's island (`IslandModel`) shows it in its own way.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [String: Session] = [:]
    /// Agents at work that no hook has reported: Codex's cloud tasks, and sessions that were open
    /// before the island was. The Agents window and page list them; the island doesn't.
    @Published private(set) var found: [String: Session] = [:]
    /// What can be seen of each agent, for the window's and the page's "What shows up here".
    @Published private(set) var coverage: [Coverage] = []
    /// The names their agents gave them, so a session has its own from its first event on.
    private var titles: [String: String] = [:]
    /// Follow only this session. Nil shows them all, taking turns.
    @Published var followed: String?
    @Published var announce: Bool = UserDefaults.standard.object(forKey: "announce") as? Bool ?? true {
        didSet { UserDefaults.standard.set(announce, forKey: "announce") }
    }

    /// "Open for a moment": sent with how long, when the session on show has news.
    let announcements = PassthroughSubject<TimeInterval, Never>()
    /// Sent when the island turns to another running session, so it can introduce it by name.
    let switches = PassthroughSubject<Session, Never>()

    /// Control messages meant for the iPhone bridge (`_Phone…`) and for the islands themselves.
    var phoneControl: ((String, [String: Any]) -> Void)?
    var displayControl: ((String, [String: Any]) -> Void)?
    /// Brings up the Agents window, or its page in the browser.
    var showAgents: (() -> Void)?
    var showPage: (() -> Void)?

    /// With several sessions running, the one whose turn it is to be shown.
    private var focusID: String?
    private var titleChecked: [String: Date] = [:]
    /// Codex subagents' own ids. Their work already shows under the session that started them.
    private var subagents: Set<String> = []
    /// A session that just finished gets the island for a moment, whoever's turn it was.
    private var spotlight: (id: String, until: Date)?

    /// How long each running session is shown before the island turns to the next.
    static let rotation: TimeInterval = 8
    /// How long Clawd jumps for joy when a turn finishes.
    static let celebration: TimeInterval = 4
    /// How long a session that has ended stays on the island, if it ended just after finishing.
    static let afterEnd: TimeInterval = 60

    private var saving: AnyCancellable?

    /// The agents you've put in an order of your own, by session, for the Agents window and its page
    /// (`arrange` in Board.swift). It keeps the places of those that have gone, in case they return.
    @Published var order: [String] = []

    init() {
        restore()
        // At most once a second, and soon after the change: the app is stopped without warning
        // when it is updated.
        saving = $sessions.combineLatest($order).dropFirst()
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { Self.save($0, $1) }
        scheduleHousekeeping()
        scheduleRotation()
    }

    // MARK: Across restarts

    /// The sessions as last seen, kept in a file so that restarting or updating the app doesn't
    /// lose them. A task list above all: its tasks are each announced once, when they're made,
    /// and never again.
    private struct Saved: Codable {
        /// When the Mac started up, in Unix seconds.
        var booted: Double
        var sessions: [Session]
        var order: [String]?
    }

    private static var file: String { Paths.dir + "/sessions.json" }

    private static var booted: Double {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        return sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 ? Double(time.tv_sec) : 0
    }

    private static func save(_ sessions: [String: Session], _ order: [String]) {
        guard let data = try? JSONEncoder().encode(Saved(booted: booted, sessions: Array(sessions.values), order: order)) else { return }
        // Written beside it and moved into place, so a restart midway can't leave half a file.
        let fresh = file + ".new"
        guard FileManager.default.createFile(atPath: fresh, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        rename(fresh, file)
    }

    private func restore() {
        guard let data = FileManager.default.contents(atPath: Self.file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        order = saved.order ?? []
        // Sessions on this Mac don't outlive a restart of the Mac itself; those in the cloud do.
        // (The start-up time shifts a little whenever the clock is set.)
        let sameRun = abs(saved.booted - Self.booted) < 120
        for s in saved.sessions where sameRun || s.entrypoint == "cloud" { sessions[s.id] = s }
        sweep()  // puts to bed, or lets go of, those that went quiet meanwhile
    }

    /// Live sessions, most deserving of attention first.
    var ordered: [Session] {
        sessions.values
            .filter { $0.phase != .idle }
            .sorted { a, b in
                a.phase.rawValue != b.phase.rawValue ? a.phase.rawValue > b.phase.rawValue : a.updatedAt > b.updatedAt
            }
    }

    /// Sessions mid-turn, in a steady order so taking turns is predictable.
    private var running: [Session] {
        sessions.values.filter(\.isBusy).sorted {
            ($0.turnStart ?? .distantPast, $0.id) < ($1.turnStart ?? .distantPast, $1.id)
        }
    }

    /// The session the island shows right now.
    var primary: Session? {
        if let id = followed, let s = sessions[id], s.phase != .idle { return s }
        let all = ordered
        if let first = all.first, first.phase == .waiting { return first }  // someone needs you: that wins
        if let spotlight, Date() < spotlight.until, let s = sessions[spotlight.id], s.phase != .idle { return s }
        if let id = focusID, let s = sessions[id], s.isBusy { return s }
        return all.first
    }

    /// The session to mirror to the phone: the same choice, but without taking turns.
    var steady: Session? {
        if let id = followed, let s = sessions[id], s.phase != .idle { return s }
        return ordered.first
    }

    /// The agent that was at work most recently, remembered across restarts. Its figure rests in
    /// the island while nothing is going on: Clawd until another agent has been used.
    private(set) var lastUsed = Agent(rawValue: UserDefaults.standard.string(forKey: "lastAgent") ?? "") ?? .claude

    /// The island stays in place, its figure resting, while no session is open.
    /// `defaults write local.clawd.island alwaysShow -bool false` keeps it out of sight until one opens.
    static let alwaysShow = UserDefaults.standard.object(forKey: "alwaysShow") as? Bool ?? true

    /// Whose figure the island shows: the session on show, or else the agent used last. Nil only
    /// when no session is open and the island has been set to keep out of sight until one is.
    var figure: Agent? {
        if let s = primary { return s.agent }
        if sessions.values.allSatisfy(\.isKeptForReview) && !Self.alwaysShow { return nil }
        return lastUsed
    }

    private func noteUsed(_ agent: Agent) {
        guard agent != lastUsed else { return }
        lastUsed = agent
        UserDefaults.standard.set(agent.rawValue, forKey: "lastAgent")
    }

    var mood: Mood {
        guard let s = primary else { return .sleeping }
        switch s.phase {
        case .waiting: return .waiting
        case .working: return .working
        case .thinking: return .thinking
        case .done: return Date().timeIntervalSince(s.phaseSince) < Self.celebration ? .happy : .resting
        case .idle: return .sleeping
        }
    }

    // MARK: Events

    func handle(_ event: [String: Any]) {
        let agent = Agent(rawValue: (event["_env"] as? [String: Any])?["agent"] as? String ?? "") ?? .claude
        let e = agent == .antigravity ? Self.fromAntigravity(event) : event
        guard let name = e["hook_event_name"] as? String else { return }
        if name.hasPrefix("_") {
            handleControl(name, e)
            return
        }

        // A Codex subagent reports from its own id as well as through the session that
        // started it; only the latter is kept, as Claude Code's subagents are.
        if name == "SubagentStart" || name == "SubagentStop" {
            if let id = e["agent_id"] as? String, !id.isEmpty {
                if subagents.count > 200 { subagents.removeAll() }
                subagents.insert(id)
                remove(id)
            }
            return
        }
        guard let sid = e["session_id"] as? String, !sid.isEmpty, !subagents.contains(sid) else { return }
        // A run stopped before it began says only that (Codex does); there's nothing to show for it.
        if name == "Interrupt" && sessions[sid] == nil { return }

        if name == "SessionEnd" {
            // `codex exec` ends its session a moment after its turn is done; Claude Code ends
            // one when you close it, which may also be just after it finished. Either way,
            // "done" stays on the island for a little while before the session goes.
            if let s = sessions[sid], s.phase == .done {
                let seq = s.seq
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.afterEnd) { [weak self] in
                    guard let self, self.sessions[sid]?.seq == seq else { return }  // it carried on after all
                    self.remove(sid)
                }
            } else {
                remove(sid)
            }
            return
        }

        let old = sessions[sid]
        // The Codex app has its engine think up suggestions for its start page. They run in "/",
        // keep no transcript, and aren't work of yours.
        if old == nil, agent == .codex, e["cwd"] as? String == "/", (e["transcript_path"] as? String ?? "").isEmpty { return }
        var s = old ?? Session(id: sid)
        s.agent = agent
        if let cwd = e["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
        if let path = e["transcript_path"] as? String, !path.isEmpty { s.transcript = path }
        if let env = e["_env"] as? [String: Any] {
            if let host = env["host"] as? String, !host.isEmpty { s.hostSession = host }
            if let entry = env["entry"] as? String, !entry.isEmpty { s.entrypoint = entry }
            if let term = env["term"] as? String, !term.isEmpty { s.terminal = term }
            if let remote = env["remote"] as? String, !remote.isEmpty { s.remoteSession = remote }
        }
        // A cloud session has no transcript here; the cloud relay sends its title instead. (Only
        // for cloud sessions: a local notification's "title" is the notification's, not the session's.)
        if s.entrypoint == "cloud", let title = e["title"] as? String, !title.isEmpty { s.title = title }
        if s.title.isEmpty, let title = titles[sid] { s.title = title }
        s.updatedAt = Date()
        s.seq += 1

        switch name {
        case "UserPromptSubmit":
            if s.awaitingBackground {
                // Not a new prompt: the background command has finished and the run carries on.
                s.awaitingBackground = false
            } else {
                beginTurn(&s)
            }
            s.setPhase(.thinking)
            s.activity = ""

        case "Background":
            // Antigravity's run has stopped for now, with a command it started still going in
            // the background. It picks up again by itself when that finishes, so this isn't "done".
            s.awaitingBackground = true
            s.setPhase(.working)
            if s.activity.isEmpty { s.activity = "Waiting for a background command" }

        case "PreToolUse":
            let tool = e["tool_name"] as? String ?? ""
            let input = e["tool_input"] as? [String: Any] ?? [:]
            if !s.isActive { beginTurn(&s) }
            if !Self.bookkeepingTools.contains(tool) { s.toolCount += 1 }
            if applyPlan(tool, input, &s) {
                if s.phase != .working { s.setPhase(.thinking) }
            } else if Self.questionTools.contains(tool) {
                s.setPhase(.waiting)
                s.waitingReason = "Has a question for you"
                s.activity = Self.question(in: input) ?? s.project
            } else if tool == "ExitPlanMode" {
                s.setPhase(.waiting)
                s.waitingReason = "Plan ready for your review"
                s.activity = s.project
            } else {
                s.setPhase(.working)
                s.activity = Self.describe(tool, input)
                if s.recent?.last != s.activity { s.recent = Array(((s.recent ?? []) + [s.activity]).suffix(30)) }
            }

        case "PermissionRequest":
            // Codex is about to ask before running something.
            let tool = e["tool_name"] as? String ?? ""
            let input = e["tool_input"] as? [String: Any] ?? [:]
            if !s.isActive { beginTurn(&s) }
            s.setPhase(.waiting)
            s.waitingReason = "Needs your permission"
            let reason = (input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            s.activity = reason.isEmpty ? Self.describe(tool, input) : reason

        case "PreInvocation":
            // Antigravity is about to call its model again. A run that was missed starts here.
            if !s.isActive {
                beginTurn(&s)
                s.setPhase(.thinking)
                s.activity = ""
            }

        case "PostToolUse":
            if s.phase == .working || s.phase == .waiting {
                s.setPhase(.thinking)
                // Keep the last tool's label briefly so rapid tool calls don't flicker.
                let seq = s.seq
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self, var cur = self.sessions[sid], cur.seq == seq, cur.phase == .thinking else { return }
                    cur.activity = ""
                    self.sessions[sid] = cur
                }
            }

        case "Notification":
            let message = e["message"] as? String ?? ""
            let kind = e["notification_type"] as? String ?? ""
            let lower = message.lowercased()
            if kind == "permission_prompt" || lower.contains("permission") {
                s.setPhase(.waiting)
                s.waitingReason = "Needs your permission"
            } else if kind == "elicitation_dialog" {
                s.setPhase(.waiting)
                s.waitingReason = "Has a question for you"
            } else if kind == "idle_prompt" || lower.contains("waiting for your input") {
                if s.phase != .done && s.phase != .idle {
                    s.setPhase(.waiting)
                    s.waitingReason = "Waiting for you"
                }
            }

        case "Stop":
            s.setPhase(.done)
            s.unseen = true
            s.turnEnd = Date()
            s.activity = ""
            s.focus = ""
            s.awaitingBackground = false
            // A turn that ends normally finishes the step it was on, if that was the last one.
            if let i = s.currentIndex, !s.steps.contains(where: { $0.status == .pending }) {
                s.steps[i].status = .completed
            }
            // Re-read the mood once the celebration is over.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.celebration + 0.1) { [weak self] in
                self?.objectWillChange.send()
            }

        case "Interrupt":
            // Stopped by hand (Codex says so; Antigravity too, as a cancelled run): no Stop follows.
            Self.interrupt(&s)

        case "PreCompact":
            if s.isActive { s.activity = "Compacting context…" }

        default:
            break  // SessionStart and the like: nothing to show yet
        }

        sessions[sid] = s
        if s.isActive { noteUsed(agent) }
        refocus()
        announceIfNeeded(old: old, new: s)
        // Claude names a session during its first turn, so look again when turns start and end.
        if agent == .claude, s.title.isEmpty || name == "UserPromptSubmit" || name == "Stop" { refreshTitle(of: sid) }
    }

    /// The turn was stopped by hand: nothing finished, so there's nothing to go and see.
    private static func interrupt(_ s: inout Session) {
        s.setPhase(.idle)
        s.unseen = nil
        s.turnEnd = Date()
        s.activity = ""
        s.focus = ""
        s.awaitingBackground = false
    }

    private func remove(_ id: String) {
        guard sessions[id] != nil else { return }
        sessions[id] = nil
        if followed == id { followed = nil }
        refocus()
    }

    /// Tools that put a question to you and wait for the answer: Claude Code's, Codex's, Antigravity's.
    private static let questionTools: Set<String> = ["AskUserQuestion", "request_user_input", "ask_question"]
    /// An agent's notes to itself about its plan and what it is on: Antigravity's, and the Codex
    /// app's running summary. They aren't work, so they aren't counted.
    private static let bookkeepingTools: Set<String> = ["update_steps", "update_focus", "mcp__codex_app__update_running_summary"]

    /// The question such a tool asks (the first, if it asks several).
    private static func question(in input: [String: Any]) -> String? {
        guard let text = (input["questions"] as? [[String: Any]])?.first?["question"] as? String else { return nil }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.isEmpty ? nil : (line.count > 80 ? String(line.prefix(79)) + "…" : line)
    }

    /// Antigravity's hooks speak a dialect of their own: camelCase fields, a conversation rather
    /// than a session, and model invocations rather than prompts. This puts an event into Claude
    /// Code's terms. Which event it is comes from the hook's settings (`_env.event`), because the
    /// payload doesn't reliably say.
    nonisolated static func fromAntigravity(_ a: [String: Any]) -> [String: Any] {
        let env = a["_env"] as? [String: Any] ?? [:]
        var e: [String: Any] = ["_env": env]
        // A subagent has a conversation of its own, under the one that started it. Its tool
        // calls show under that one; its own starting and stopping aren't the session's.
        let conversation = a["conversationId"] as? String ?? ""
        let root = a["rootConversationId"] as? String ?? ""
        let subagent = !root.isEmpty && root != conversation
        e["session_id"] = subagent ? root : conversation
        if let cwd = a["cwd"] as? String, !cwd.isEmpty {
            e["cwd"] = cwd
        } else {
            e["cwd"] = (a["workspacePaths"] as? [String])?.first
        }
        e["transcript_path"] = a["transcriptPath"]
        let call = a["toolCall"] as? [String: Any]
        e["tool_name"] = call?["name"]
        e["tool_input"] = call?["args"]

        let name = env["event"] as? String ?? a["hookEventName"] as? String ?? ""
        switch name {
        case "PreToolUse", "PostToolUse":
            // Steps that aren't tool calls arrive without one; they only show the session is alive.
            e["hook_event_name"] = call == nil ? "Alive" : name
        case _ where subagent:
            e["hook_event_name"] = "Alive"
        case "PreInvocation":
            // The first model call of a run is where the turn begins.
            e["hook_event_name"] = (a["invocationNum"] as? Int ?? 0) == 0 ? "UserPromptSubmit" : "PreInvocation"
        case "Stop":
            if a["continuationActive"] as? Bool == true {
                e["hook_event_name"] = "Alive"  // it carries straight on
            } else if a["terminationReason"] as? String == "USER_CANCELED" {
                e["hook_event_name"] = "Interrupt"
            } else if a["fullyIdle"] as? Bool == false {
                e["hook_event_name"] = "Background"  // paused on a background command; it will be back
            } else {
                e["hook_event_name"] = "Stop"
            }
        default:
            e["hook_event_name"] = name.isEmpty ? "Alive" : name
        }
        return e
    }

    private func beginTurn(_ s: inout Session) {
        s.turnStart = Date()
        s.turnEnd = nil
        s.unseen = nil
        s.toolCount = 0
        s.focus = ""
        s.awaitingBackground = false
        if !s.steps.isEmpty && s.steps.allSatisfy({ $0.status == .completed }) { s.steps = [] }
    }

    /// Understands the plan/todo tools of Claude Code (CLI and desktop app), Codex and Antigravity. Returns true if `tool` was one.
    private func applyPlan(_ tool: String, _ input: [String: Any], _ s: inout Session) -> Bool {
        func status(_ raw: Any?) -> StepStatus {
            switch raw as? String {
            case "in_progress": return .inProgress
            case "completed", "done": return .completed
            default: return .pending
            }
        }
        func steps(from raw: Any?) -> [PlanStep]? {
            guard let items = raw as? [[String: Any]] else { return nil }
            return items.compactMap { item in
                guard let title = (item["content"] as? String) ?? (item["subject"] as? String) ?? (item["step"] as? String)
                        ?? (item["title"] as? String),
                      !title.isEmpty else { return nil }
                return PlanStep(title: title, status: status(item["status"]))
            }
        }

        if tool == "TodoWrite" {
            if let new = steps(from: input["todos"]) { s.steps = new }
            return true
        }

        // Antigravity: its step list ("steps", each with a title, "done" when finished), and a
        // line saying what it is on, which stands until the next one.
        if tool == "update_steps" {
            if let new = steps(from: input["steps"]) { s.steps = new }
            return true
        }
        if tool == "update_focus" {
            if let focus = (input["focus"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !focus.isEmpty {
                s.focus = focus.count > 80 ? String(focus.prefix(79)) + "…" : focus
            }
            return true
        }
        // The Codex app says what it is on as three labels: "Running", "Ran", "the test suite".
        if tool.hasSuffix("__update_running_summary") {
            if let labels = input["labels"] as? [String], labels.count >= 3 {
                let focus = "\(labels[0]) \(labels[2])".trimmingCharacters(in: .whitespacesAndNewlines)
                if !focus.isEmpty { s.focus = focus.count > 80 ? String(focus.prefix(79)) + "…" : focus }
            }
            return true
        }

        // The Claude desktop app's plan ("items"), and Codex's ("plan", of steps).
        if tool == "update_plan" || tool.hasSuffix("__update_plan") {
            if let new = steps(from: input["items"] ?? input["plan"]) { s.steps = new }
            if input["advance"] as? Bool == true {
                if let i = s.currentIndex { s.steps[i].status = .completed }
                if let next = s.steps.firstIndex(where: { $0.status == .pending }) { s.steps[next].status = .inProgress }
            }
            for raw in input["done"] as? [Any] ?? [] {
                if let n = raw as? Int, s.steps.indices.contains(n - 1) { s.steps[n - 1].status = .completed }
            }
            if let n = input["start"] as? Int, s.steps.indices.contains(n - 1) { s.steps[n - 1].status = .inProgress }
            return true
        }

        if tool == "TaskCreate" {
            s.taskCounter += 1
            let title = (input["subject"] as? String) ?? (input["description"] as? String) ?? "Task \(s.taskCounter)"
            s.steps.append(PlanStep(title: title, status: .pending, taskID: String(s.taskCounter)))
            return true
        }

        if tool == "TaskUpdate" {
            let id = (input["taskId"] as? String) ?? (input["taskId"] as? Int).map(String.init) ?? ""
            // Tasks are numbered in the order they're made. If some were made before this app was
            // listening, the next one made still gets the right number.
            if let number = Int(id) { s.taskCounter = max(s.taskCounter, number) }
            if let i = s.steps.firstIndex(where: { $0.taskID == id }) {
                if let raw = input["status"] as? String {
                    if raw == "deleted" { s.steps.remove(at: i); return true }
                    s.steps[i].status = status(raw)
                }
                if let subject = input["subject"] as? String, !subject.isEmpty { s.steps[i].title = subject }
            } else if let number = Int(id), let subject = input["subject"] as? String, !subject.isEmpty,
                      input["status"] as? String != "deleted" {
                // One this app never saw being made, named now: it takes its place in the list.
                let later = s.steps.firstIndex { ($0.taskID.flatMap(Int.init) ?? 0) > number } ?? s.steps.count
                s.steps.insert(PlanStep(title: subject, status: status(input["status"]), taskID: id), at: later)
            }
            return true
        }

        return tool == "TaskList" || tool == "TaskGet"
    }

    /// A short human label for a tool call, e.g. "Editing Views.swift". Knows the tools of
    /// Claude Code, Codex and Antigravity (whose arguments are capitalised: "CommandLine").
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        func str(_ keys: String...) -> String? {
            for key in keys {
                if let v = input[key] as? String {
                    let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { return t }
                }
            }
            return nil
        }
        func clip(_ s: String, _ max: Int) -> String {
            let line = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
            return line.count > max ? String(line.prefix(max - 1)) + "…" : line
        }
        func file(_ keys: String...) -> String {
            for key in keys.isEmpty ? ["file_path"] : keys {
                if let path = str(key) { return (path as NSString).lastPathComponent }
            }
            return "a file"
        }
        func command() -> String? {
            // Codex's shell takes a string or an argv array, often wrapped in "bash -lc '…'".
            var text = str("command", "cmd", "CommandLine")
            if text == nil, let argv = input["command"] as? [String] { text = argv.last }
            guard var line = text?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { return nil }
            for shell in ["bash -lc ", "zsh -lc ", "sh -c ", "bash -c ", "zsh -c "] where line.hasPrefix(shell) {
                line = String(line.dropFirst(shell.count)).trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            }
            return line
        }

        switch tool {
        case "Bash", "exec_command", "shell", "local_shell", "shell_command", "unified_exec":
            if let d = str("description") { return clip(d, 64) }
            if let c = command() { return "Running " + clip(c, 48) }
            return "Running a command"
        case "run_command":
            if let d = str("toolSummary", "description") { return clip(d, 64) }
            if let c = command() { return "Running " + clip(c, 48) }
            return "Running a command"
        case "Read": return "Reading \(file())"
        case "Edit", "MultiEdit": return "Editing \(file())"
        case "Write": return "Writing \(file())"
        case "NotebookEdit": return "Editing \(file("notebook_path"))"
        case "Grep": return str("pattern").map { "Searching for “\(clip($0, 32))”" } ?? "Searching the code"
        case "Glob": return str("pattern").map { "Finding \(clip($0, 40))" } ?? "Finding files"
        case "WebSearch", "web_search", "search_web":
            return str("query", "Query").map { "Searching the web for “\(clip($0, 30))”" } ?? "Searching the web"
        case "WebFetch", "read_url_content":
            if let u = str("url", "Url", "URL"), let host = URL(string: u)?.host { return "Fetching \(host)" }
            return "Fetching a page"
        case "Task", "Agent", "spawn_agent", "invoke_subagent":
            return str("description", "Description", "message").map { "Agent: \(clip($0, 52))" } ?? "Running an agent"
        case "Skill": return str("skill").map { "Using the \($0) skill" } ?? "Using a skill"
        case "ToolSearch": return "Loading tools"
        // Codex
        case "apply_patch":
            return Self.describePatch(str("command", "input", "patch") ?? (input["command"] as? [String])?.last ?? "")
        case "view_image": return "Looking at an image"
        // Antigravity
        case "read_file", "view_file", "view_file_outline", "view_code_item":
            return "Reading \(file("Path", "AbsolutePath", "File", "TargetFile"))"
        case "write_file", "write_to_file": return "Writing \(file("Path", "TargetFile", "AbsolutePath"))"
        case "edit_file", "replace_file_content", "multi_replace_file_content":
            return "Editing \(file("Path", "TargetFile", "AbsolutePath"))"
        case "list_dir": return "Looking in \(file("DirectoryPath", "Path"))"
        case "grep_search": return str("Query", "query").map { "Searching for “\(clip($0, 32))”" } ?? "Searching the code"
        case "find_by_name": return str("Pattern", "pattern").map { "Finding \(clip($0, 40))" } ?? "Finding files"
        case "codebase_search": return "Searching the code"
        case "generate_image": return "Making an image"
        default:
            if tool.hasPrefix("browser_") { return "Using the browser" }
            guard tool.hasPrefix("mcp__") else {
                // Antigravity's and Codex's other tools are snake_case: "manage_task" → "Manage task".
                guard tool.contains("_"), tool == tool.lowercased() else { return tool }
                let words = tool.replacingOccurrences(of: "_", with: " ")
                return words.prefix(1).uppercased() + words.dropFirst()
            }
            let parts = tool.components(separatedBy: "__")
            let action = (parts.last ?? tool).replacingOccurrences(of: "_", with: " ")
            var server = parts.count > 2 ? parts[1].replacingOccurrences(of: "_", with: " ") : ""
            if UUID(uuidString: server) != nil { server = "" }  // connector ids aren't readable
            let label = action.prefix(1).uppercased() + action.dropFirst()
            return server.isEmpty ? label : "\(server): \(action)"
        }
    }

    /// "Editing Model.swift", or "Editing Model.swift and 2 more", from a Codex patch's file headers.
    static func describePatch(_ patch: String) -> String {
        var files: [(verb: String, name: String)] = []
        for line in patch.split(whereSeparator: \.isNewline) {
            for (marker, verb) in [("*** Update File: ", "Editing"), ("*** Add File: ", "Writing"), ("*** Delete File: ", "Deleting")]
            where line.hasPrefix(marker) {
                let path = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                files.append((verb: verb, name: (path as NSString).lastPathComponent))
            }
        }
        guard let first = files.first else { return "Editing files" }
        return files.count == 1 ? "\(first.verb) \(first.name)" : "\(first.verb) \(first.name) and \(files.count - 1) more"
    }

    // MARK: Titles

    /// Claude Code writes a session's title into its transcript. The newest one is near the
    /// end, so only the tail is read, off the main thread.
    private func refreshTitle(of id: String) {
        guard let path = sessions[id]?.transcript, !path.isEmpty else { return }
        if let last = titleChecked[id], Date().timeIntervalSince(last) < 4 { return }
        titleChecked[id] = Date()
        DispatchQueue.global(qos: .utility).async {
            guard let handle = FileHandle(forReadingAtPath: path) else { return }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
            guard let data = try? handle.readToEnd() else { return }
            let text = String(decoding: data, as: UTF8.self)
            // A name you gave it wins over the one Claude came up with.
            guard let marker = text.range(of: "\"customTitle\":", options: .backwards)
                    ?? text.range(of: "\"aiTitle\":", options: .backwards),
                  let open = text[marker.upperBound...].firstIndex(of: "\"") else { return }
            // Take the JSON string that follows, honouring escapes, and let the JSON parser unescape it.
            var end = text.index(after: open)
            var escaped = false
            while end < text.endIndex {
                let c = text[end]
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { break }
                end = text.index(after: end)
            }
            guard end < text.endIndex,
                  let title = try? JSONSerialization.jsonObject(with: Data(text[open...end].utf8), options: [.fragmentsAllowed]) as? String else { return }
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { [weak self] in
                guard let self, !clean.isEmpty, var s = self.sessions[id], s.title != clean else { return }
                s.title = clean
                self.sessions[id] = s
            }
        }
    }

    // MARK: Taking turns

    /// Keeps the turn-taking pointer on a session that is still running.
    private func refocus() {
        if let id = focusID, sessions[id]?.isBusy == true { return }
        focusID = running.first?.id
    }

    private func scheduleRotation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rotation) { [weak self] in
            self?.rotate()
            self?.scheduleRotation()
        }
    }

    /// With two or more sessions mid-turn and nobody followed, move on to the next one.
    private func rotate() {
        let list = running
        guard followed == nil, list.count >= 2, !sessions.values.contains(where: { $0.phase == .waiting }) else { return }
        let index = list.firstIndex { $0.id == focusID } ?? -1
        let next = list[(index + 1) % list.count]
        guard next.id != focusID else { return }
        focusID = next.id
        objectWillChange.send()
        switches.send(next)
    }

    /// Shows `id` straight away (from the panel's session list).
    func follow(_ id: String?) {
        followed = followed == id ? nil : id
    }

    // MARK: Opening a session

    private static let terminals = [
        "Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2",
        "vscode": "com.microsoft.VSCode", "ghostty": "com.mitchellh.ghostty",
        "WarpTerminal": "dev.warp.Warp-Stable", "WezTerm": "com.github.wez.wezterm",
    ]

    /// Brings up the session itself: in the Claude desktop app if it runs there or in Claude's
    /// cloud, otherwise the terminal it was started from. A Codex or Antigravity session brings
    /// up its terminal if it was started from one, otherwise the Codex or Antigravity app.
    func open(_ session: Session) {
        markSeen(session.id)
        let workspace = NSWorkspace.shared
        if let link = Self.codexLink(session), workspace.urlForApplication(toOpen: link) != nil {
            workspace.open(link)
            return
        }
        if session.agent != .claude {
            if let bundle = Self.terminals[session.terminal], let app = workspace.urlForApplication(withBundleIdentifier: bundle) {
                workspace.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            } else if let app = Self.application(for: session.agent) {
                workspace.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }
        if session.hostSession.hasPrefix("local_"),
           session.hostSession.dropFirst(6).allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
           let url = URL(string: "claude://code/continue?session=\(session.hostSession)") {
            workspace.open(url)
            return
        }
        if let link = Self.cloudLinks(session.remoteSession) {
            // Without the desktop app to take claude:// links, the session opens on claude.ai.
            workspace.open(workspace.urlForApplication(toOpen: link.app) != nil ? link.app : link.web)
            return
        }
        let bundle = Self.terminals[session.terminal] ?? "com.anthropic.claudefordesktop"
        if let app = workspace.urlForApplication(withBundleIdentifier: bundle) {
            workspace.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Straight to a Codex thread: in the Codex app for one that runs there, on chatgpt.com for a
    /// cloud task. Nil for a session in a terminal, or on another machine of yours.
    nonisolated static func codexLink(_ session: Session) -> URL? {
        guard session.agent == .codex, session.terminal.isEmpty else { return nil }
        if session.id.hasPrefix(Lookout.codexHosted) {
            guard let id = UUID(uuidString: String(session.id.dropFirst(Lookout.codexHosted.count))) else { return nil }
            return URL(string: "codex://threads/\(id.uuidString.lowercased())?hostId=durable")
        }
        if session.id.hasPrefix(Lookout.codexCloud) {
            guard let id = UUID(uuidString: String(session.id.dropFirst(Lookout.codexCloud.count))) else { return nil }
            return URL(string: "https://chatgpt.com/c/\(id.uuidString.lowercased())")
        }
        guard !session.isCloud, let id = UUID(uuidString: session.id) else { return nil }
        return URL(string: "codex://threads/\(id.uuidString.lowercased())")
    }

    /// The app a session opens in, for the button that does it.
    static func destination(of session: Session) -> String {
        if session.id.hasPrefix(Lookout.codexCloud) { return "ChatGPT" }
        let hosted = session.agent == .claude && (session.hostSession.hasPrefix("local_") || cloudLinks(session.remoteSession) != nil)
        if !hosted, let name = terminalNames[session.terminal] { return name }
        return session.agent.name
    }

    private static let terminalNames = [
        "Apple_Terminal": "Terminal", "iTerm.app": "iTerm", "vscode": "VS Code",
        "ghostty": "Ghostty", "WarpTerminal": "Warp", "WezTerm": "WezTerm",
    ]

    /// What a click does on the island as it stands: goes to the session on show, or, with nothing
    /// going on, to the home of the agent resting there.
    func openShowing() {
        if let s = primary {
            open(s)
        } else {
            openHome(of: figure ?? lastUsed)
        }
    }

    /// Claude Code's own page: in the Claude desktop app, or on claude.ai without it. For Codex
    /// and Antigravity, their app.
    func openHome(of agent: Agent) {
        let workspace = NSWorkspace.shared
        if agent == .claude {
            let app = URL(string: "claude://code")!, web = URL(string: PhoneState.claudeCodeLink)!
            workspace.open(workspace.urlForApplication(toOpen: app) != nil ? app : web)
        } else if let app = Self.application(for: agent) {
            workspace.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// The Codex or Antigravity app, wherever it is installed.
    private static func application(for agent: Agent) -> URL? {
        let bundles: [String], names: [String]
        switch agent {
        case .claude:
            bundles = ["com.anthropic.claudefordesktop"]
            names = ["Claude.app"]
        case .codex:
            bundles = ["com.openai.codex"]
            names = ["Codex.app"]
        case .antigravity:
            bundles = ["com.google.antigravity"]
            names = ["Antigravity.app", "Antigravity IDE.app"]
        }
        for bundle in bundles {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) { return url }
        }
        for folder in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for name in names where FileManager.default.fileExists(atPath: folder + "/" + name) {
                return URL(fileURLWithPath: folder + "/" + name)
            }
        }
        return nil
    }

    /// Links to a cloud session, if `id` is one ("cse_…" or "session_…"): the desktop app opens
    /// claude://code/<id>, and claude.ai has the same session at /code/<id>.
    nonisolated static func cloudLinks(_ id: String) -> (app: URL, web: URL)? {
        guard id.count <= 100,
              let prefix = ["cse_", "session_"].first(where: { id.hasPrefix($0) }),
              id.count > prefix.count,
              id.dropFirst(prefix.count).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }),
              let app = URL(string: "claude://code/\(id)"),
              let web = URL(string: "https://claude.ai/code/\(id)") else { return nil }
        return (app, web)
    }

    // MARK: Finished, and looked at

    /// Takes a finished session off the Finished list: you've been to see it.
    func markSeen(_ id: String) {
        if sessions[id]?.unseen == true { sessions[id]?.unseen = nil }
        if let s = found[id], s.unseen == true {
            dismissed[id] = s.updatedAt.timeIntervalSince1970
            found[id] = nil
        }
    }

    func markAllSeen() {
        for id in sessions.filter({ $0.value.unseen == true }).keys { markSeen(id) }
        for id in found.filter({ $0.value.unseen == true }).keys { markSeen(id) }
    }

    /// Finished cloud tasks you've cleared, and when each had last changed. Codex goes on listing
    /// them until you read them there.
    private var dismissed = UserDefaults.standard.dictionary(forKey: "dismissed") as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(dismissed, forKey: "dismissed") }
    }

    // MARK: What the hooks don't say

    /// Takes in what the lookout has read from the agents' own records.
    func learn(_ sightings: Sightings) {
        titles = sightings.titles
        for sign in sightings.signs { note(sign) }
        settleHosted()
        for (id, s) in sessions {
            var next = s
            if let title = sightings.titles[id], !title.isEmpty, title != s.title,
               s.title.isEmpty || sightings.settled.contains(id) { next.title = title }
            // Claude Code sends no event for a turn stopped by hand, but its own record goes quiet.
            // Ten seconds' grace, so a "Stop" or a permission request still on its way comes first.
            if s.agent == .claude, s.isBusy, let quiet = sightings.quietSince[id],
               quiet > s.updatedAt.addingTimeInterval(2), Date().timeIntervalSince(quiet) > 10 {
                Self.interrupt(&next)
            }
            if next != s { sessions[id] = next }
        }

        var fresh: [String: Session] = [:]
        for s in sightings.sessions where sessions[s.id] == nil && !subagents.contains(s.id) {
            if let cleared = dismissed[s.id], s.unseen == true, s.updatedAt.timeIntervalSince1970 <= cleared { continue }
            fresh[s.id] = s
        }
        if fresh != found { found = fresh }
        let listed = Set(sightings.sessions.map(\.id))
        if dismissed.keys.contains(where: { !listed.contains($0) }) { dismissed = dismissed.filter { listed.contains($0.key) } }
        if sightings.coverage != coverage { coverage = sightings.coverage }
    }

    // MARK: Codex tasks that OpenAI runs

    /// How long a task with a cloud environment may go without a sign of life: briefly if Codex has
    /// been in front since the last one, because then its end isn't logged, and much longer if not.
    /// In three weeks of the app's log 2 pauses in 100 were longer than the first, none than the
    /// second. A task that was only pausing comes back with its next sign.
    private static let watchedSilence: TimeInterval = 60
    private static let hostedSilence: TimeInterval = 600
    /// The tasks you've had Codex in front for since their last sign of life.
    private var watched: Set<String> = []
    /// When the turn under way began, for one that comes back to life after such a pause.
    private var hostedStarts: [String: Date] = [:]

    private var codexInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.openai.codex" }

    /// Turns news from the Codex app's log into the events a hook would have sent, so that the
    /// island, the window, the page and the phone all treat such a task like any other.
    private func note(_ sign: CodexSign) {
        let old = sessions[sign.id]
        if sign.kind == .seen { return markSeen(sign.id) }
        if let old, sign.date < old.updatedAt { return }  // from before the island was restarted
        let plain = sign.id.hasPrefix(Lookout.codexCloud)
        watched.remove(sign.id)

        func event(_ name: String, _ more: [String: Any] = [:]) {
            handle(["session_id": sign.id, "hook_event_name": name, "title": sign.title,
                    "_env": ["agent": Agent.codex.rawValue, "entry": "cloud"]].merging(more) { $1 })
        }
        func begin(_ start: Date) {
            event("UserPromptSubmit")
            sessions[sign.id]?.turnStart = start
            if plain {
                sessions[sign.id]?.setPhase(.working)
                sessions[sign.id]?.activity = "Working"
            }
        }
        switch sign.kind {
        case .started:
            if old?.isActive == true {
                sessions[sign.id]?.setPhase(plain ? .working : .thinking)  // more from you in the same turn
            } else {
                hostedStarts[sign.id] = sign.date
                begin(sign.date)
            }
        case .alive:
            if old?.isActive == true {
                sessions[sign.id]?.setPhase(.thinking)
            } else {
                begin(hostedStarts[sign.id] ?? sign.date)
            }
        case .asked(let permission):
            event("Notification", ["notification_type": permission ? "permission_prompt" : "elicitation_dialog"])
        case .ended:
            // The app says so twice, a few seconds apart.
            if let end = old?.turnEnd, old?.isActive == false, sign.date.timeIntervalSince(end) < 10 { return }
            hostedStarts[sign.id] = nil
            event("Stop")
            sessions[sign.id]?.turnEnd = sign.date
            if codexInFront { markSeen(sign.id) }
        case .stopped:
            hostedStarts[sign.id] = nil
            event("Interrupt")
        case .seen:
            break
        }
        sessions[sign.id]?.updatedAt = sign.date
    }

    /// What the log leaves out, because you were looking at Codex at the time.
    private func settleHosted() {
        let inFront = codexInFront
        for (id, s) in sessions where id.hasPrefix(Lookout.codexHosted) || id.hasPrefix(Lookout.codexCloud) {
            if inFront, s.isActive { watched.insert(id) }
            if s.phase == .waiting, inFront, Date().timeIntervalSince(s.phaseSince) > 5 {
                sessions[id]?.setPhase(id.hasPrefix(Lookout.codexCloud) ? .working : .thinking)
                sessions[id]?.activity = id.hasPrefix(Lookout.codexCloud) ? "Working" : ""
                sessions[id]?.updatedAt = Date()
            } else if s.isBusy, id.hasPrefix(Lookout.codexHosted),
                      Date().timeIntervalSince(s.updatedAt) > (watched.contains(id) ? Self.watchedSilence : Self.hostedSilence) {
                Self.interrupt(&sessions[id]!)
                watched.remove(id)
            }
        }
    }

    // MARK: Announcements (the island briefly opens itself for news)

    private func announceIfNeeded(old: Session?, new: Session) {
        guard announce, followed == nil || followed == new.id else { return }
        let oldPhase = old?.phase ?? .idle
        if new.phase != oldPhase {
            switch new.phase {
            case .waiting:
                announcements.send(8)
            case .done:
                // A finished turn gets the island for a moment even if another session had it.
                spotlight = (new.id, Date().addingTimeInterval(5))
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in self?.objectWillChange.send() }
                announcements.send(5)
            default:
                break
            }
        } else if new.isActive, new.total > 0, primary?.id == new.id,
                  new.currentIndex != old?.currentIndex || new.total != old?.total {
            announcements.send(3.5)
        }
    }

    // MARK: Housekeeping

    private func scheduleHousekeeping() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.sweep()
            self?.scheduleHousekeeping()
        }
    }

    /// Interrupted turns never send Stop, so quiet sessions are put to bed after a while, and
    /// sessions that were never closed are let go of in the end. Antigravity says nothing when a
    /// conversation is closed, so its sessions are let go of sooner: an hour after they last did
    /// anything. A finished turn you haven't been to see is held on to for a day.
    private func sweep() {
        let now = Date()
        for (id, s) in sessions {
            let quiet = now.timeIntervalSince(s.updatedAt)
            var next = s
            switch s.phase {
            case .thinking where quiet > 10 * 60: next.setPhase(.idle)
            // A background command that never ends (a dev server, say) isn't work to wait for.
            case .working where s.awaitingBackground && quiet > 10 * 60: next.setPhase(.idle)
            case .working where quiet > 45 * 60: next.setPhase(.idle)
            case .waiting where quiet > 12 * 3600: next.setPhase(.idle)
            case .done where quiet > 20 * 60: next.setPhase(.idle)
            case .idle where quiet > (s.unseen == true ? 24 * 3600 : s.quietLimit):
                sessions[id] = nil
                if followed == id { followed = nil }
                continue
            default: break
            }
            if next != s { sessions[id] = next }
        }
        refocus()
    }

    // MARK: Control messages (testing and scripting, sent over the same socket)

    private func handleControl(_ name: String, _ e: [String: Any]) {
        switch name {
        case "_Clear":
            sessions = [:]
            followed = nil
            focusID = nil
        case "_Follow":
            followed = e["session"] as? String
        case "_Open":
            openShowing()
        case "_Agents":
            showAgents?()
        case "_Quit":
            NSApp.terminate(nil)
        default:
            if name.hasPrefix("_Phone") { phoneControl?(name, e) } else { displayControl?(name, e) }
        }
    }
}

// MARK: - One display's island

/// How far the system's own island currently reaches to each side of the camera, in points.
/// At rest that is half the cutout; with a Live Activity showing it is wider.
struct SystemIsland: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
}

/// The state of the island on one display: where it sits, whether it is open, and what it is
/// announcing. What it shows comes from the shared `SessionStore`.
@MainActor
final class IslandModel: ObservableObject {
    enum Mode: Equatable { case compact, peek, full }
    enum Placement: Equatable { case inside, beside }

    let store: SessionStore
    /// "island", or "bar0", "bar1"… for displays that show Clawd in the menu bar.
    let tag: String

    @Published var hovering = false
    @Published var pinned = false
    @Published private(set) var peeking = false
    @Published var metrics = IslandMetrics()
    @Published var system = SystemIsland()
    /// The name of the session the island has just turned to, while it is being introduced.
    @Published private(set) var banner: String?
    @Published private(set) var blinking = false

    /// Laid-out size of the pill, reported by the view; used for hover hit-testing.
    var pillSize: CGSize = .zero
    /// Pointer events seen by the global monitor (diagnostics only).
    var pointerEvents = 0
    /// Lets a test pretend the system's island is a given width for a while.
    var systemHeldUntil = Date.distantPast
    /// Lets a test place a pretend pointer, in screen coordinates.
    var simulatePointer: ((CGPoint) -> Void)?

    private var peekWork: DispatchWorkItem?
    private var bannerWork: DispatchWorkItem?
    private var subscriptions: Set<AnyCancellable> = []

    init(store: SessionStore, tag: String) {
        self.store = store
        self.tag = tag
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        store.announcements.sink { [weak self] seconds in self?.peek(for: seconds) }.store(in: &subscriptions)
        store.switches.sink { [weak self] session in self?.introduce(session) }.store(in: &subscriptions)
    }

    var primary: Session? { store.primary }
    var mood: Mood { store.mood }

    /// Whose figure to draw. Nil only if the island has been set to keep out of sight while no session is open.
    var figure: Agent? { store.figure }
    var isPresent: Bool { figure != nil }

    /// The status glyph to the right of the figure shows only while something is going on. At
    /// rest the figure is on its own.
    var showsStatus: Bool { primary != nil }

    var mode: Mode {
        if hovering || pinned { return .full }
        return peeking ? .peek : .compact
    }

    /// Clawd lives inside the island while the system isn't using it, and steps out to a
    /// bubble on its left for as long as a system Live Activity is showing there.
    var placement: Placement {
        guard metrics.hasIsland else { return .inside }
        return max(system.left, system.right) > metrics.cutoutWidth / 2 + 3 ? .beside : .inside
    }

    /// Width kept clear around the camera for the system's island (kept symmetric so the pill stays centred).
    var reservedWidth: CGFloat {
        metrics.hasIsland ? min(2 * max(system.left, system.right), 300) : 0
    }

    // MARK: Geometry shared by the view and the hit-testing

    static let bubbleGap: CGFloat = 6
    static let panelWidth: CGFloat = 440

    private var inMenuBar: Bool { metrics.style == .menuBar }

    /// Width of the bubble on this display: the figure and, while something is going on, a status glyph.
    var bubbleWidth: CGFloat { BandRow.bubbleWidth(scale: metrics.scale, counts: !inMenuBar, status: showsStatus) }

    /// Width of the name that scrolls through when the island turns to another session.
    var bannerWidth: CGFloat { inMenuBar ? 120 : 150 }

    var pillWidth: CGFloat {
        guard mode == .compact else {
            return inMenuBar ? Self.panelWidth : max(Self.panelWidth, reservedWidth + 240)
        }
        let extra = banner == nil ? 0 : bannerWidth + 8
        if inMenuBar || placement == .beside { return bubbleWidth + extra }
        // At rest only the figure's wing, on the left of the camera.
        return (showsStatus ? BandRow.wings : BandRow.wing) + reservedWidth + extra
    }

    /// Where the pill's centre sits relative to the island's centre (or, in a menu bar, its slot).
    var pillOffsetX: CGFloat {
        if inMenuBar {
            // The slot holds the whole bubble. Wider than that (open, or introducing a session),
            // the pill grows leftwards, keeping its right edge in the slot. Narrower (the figure
            // on its own), it keeps to the slot's left, where the figure stands in the whole bubble.
            let slot = BandRow.bubbleWidth(scale: metrics.scale, counts: false)
            return -abs(pillWidth - slot) / 2
        }
        guard mode == .compact else { return 0 }
        if placement == .beside { return -(system.left + Self.bubbleGap + pillWidth / 2) }
        // The left wing stays put beside the camera; anything else goes to its right.
        return (pillWidth - BandRow.wings - reservedWidth) / 2
    }

    // MARK: Opening by itself

    func peek(for seconds: TimeInterval) {
        peekWork?.cancel()
        peeking = true
        let work = DispatchWorkItem { [weak self] in self?.peeking = false }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Scrolls the new session's name through the island, then blinks over to its progress.
    private func introduce(_ session: Session) {
        guard mode == .compact else { return }
        bannerWork?.cancel()
        banner = session.name
        let reading = min(5.5, max(2.6, Double(session.name.count) * 0.12))
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.banner = nil
            self.blinking = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.blinking = false }
        }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + reading, execute: work)
    }

    // MARK: Control messages addressed to islands

    func control(_ name: String, _ e: [String: Any]) {
        // Without a "display" these go to the island itself; with one, to the display named.
        guard (e["display"] as? String ?? "island") == tag || e["display"] as? String == "all" else { return }
        switch name {
        case "_Pin":
            pinned = e["value"] as? Bool ?? !pinned
        case "_Peek":
            peek(for: e["seconds"] as? Double ?? 3)
        case "_System":
            if let left = e["left"] as? Double, let right = e["right"] as? Double {
                systemHeldUntil = Date().addingTimeInterval(e["seconds"] as? Double ?? 5)
                system = SystemIsland(left: left, right: right)
            }
        case "_Pointer":
            if let x = e["x"] as? Double, let y = e["y"] as? Double { simulatePointer?(CGPoint(x: x, y: y)) }
        case "_Stats":
            let stats: [String: Any] = [
                "display": tag, "style": "\(metrics.style)", "pointerEvents": pointerEvents,
                "hovering": hovering, "pinned": pinned, "sessions": store.sessions.count,
                "pill": [pillSize.width, pillSize.height], "mode": "\(mode)", "centerX": metrics.centerX,
                "top": metrics.screenFrame.maxY - metrics.topInset, "placement": "\(placement)",
                "system": [system.left, system.right], "offsetX": pillOffsetX,
                "showing": primary?.name ?? "", "followed": store.followed ?? "", "banner": banner ?? "",
                "figure": figure?.rawValue ?? "", "present": isPresent, "status": showsStatus,
            ]
            if let path = e["path"] as? String, let data = try? JSONSerialization.data(withJSONObject: stats) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        default:
            break
        }
    }
}

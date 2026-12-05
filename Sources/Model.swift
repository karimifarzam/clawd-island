import AppKit
import Combine
import SwiftUI

// MARK: - Session state

/// What a Claude session is doing. Higher raw values win the island when several sessions are live.
enum Phase: Int {
    case idle = 0, done, thinking, working, waiting
}

enum StepStatus: Equatable {
    case pending, inProgress, completed
}

struct PlanStep: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var status: StepStatus
    var taskID: String? = nil
}

struct Session: Identifiable, Equatable {
    let id: String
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
    var waitingReason = ""
    var steps: [PlanStep] = []
    var taskCounter = 0
    var turnStart: Date? = nil
    var turnEnd: Date? = nil
    var updatedAt = Date()
    var toolCount = 0
    var seq = 0

    mutating func setPhase(_ new: Phase) {
        guard new != phase else { return }
        phase = new
        phaseSince = Date()
    }

    var project: String {
        if cwd.isEmpty || cwd.contains("/scratch-workspaces/") { return "Claude" }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? "Claude" : name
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

    var activityLine: String { activity.isEmpty ? "Thinking…" : activity }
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

/// Every Claude session this Mac is running, kept up to date from hook events. There is one
/// store; each display's island (`IslandModel`) shows it in its own way.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [String: Session] = [:]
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

    /// With several sessions running, the one whose turn it is to be shown.
    private var focusID: String?
    private var titleChecked: [String: Date] = [:]
    /// A session that just finished gets the island for a moment, whoever's turn it was.
    private var spotlight: (id: String, until: Date)?

    /// How long each running session is shown before the island turns to the next.
    static let rotation: TimeInterval = 8
    /// How long Clawd jumps for joy when a turn finishes.
    static let celebration: TimeInterval = 4

    init() {
        scheduleHousekeeping()
        scheduleRotation()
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

    func handle(_ e: [String: Any]) {
        guard let name = e["hook_event_name"] as? String else { return }
        if name.hasPrefix("_") {
            handleControl(name, e)
            return
        }
        guard let sid = e["session_id"] as? String, !sid.isEmpty else { return }

        if name == "SessionEnd" {
            sessions[sid] = nil
            if followed == sid { followed = nil }
            refocus()
            return
        }

        let old = sessions[sid]
        var s = old ?? Session(id: sid)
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
        s.updatedAt = Date()
        s.seq += 1

        switch name {
        case "UserPromptSubmit":
            beginTurn(&s)
            s.setPhase(.thinking)
            s.activity = ""

        case "PreToolUse":
            let tool = e["tool_name"] as? String ?? ""
            let input = e["tool_input"] as? [String: Any] ?? [:]
            if !s.isActive { beginTurn(&s) }
            s.toolCount += 1
            if applyPlan(tool, input, &s) {
                if s.phase != .working { s.setPhase(.thinking) }
            } else if tool == "AskUserQuestion" {
                s.setPhase(.waiting)
                s.waitingReason = "Has a question for you"
                s.activity = s.project
            } else if tool == "ExitPlanMode" {
                s.setPhase(.waiting)
                s.waitingReason = "Plan ready for your review"
                s.activity = s.project
            } else {
                s.setPhase(.working)
                s.activity = Self.describe(tool, input)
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
            s.turnEnd = Date()
            s.activity = ""
            // A turn that ends normally finishes the step it was on, if that was the last one.
            if let i = s.currentIndex, !s.steps.contains(where: { $0.status == .pending }) {
                s.steps[i].status = .completed
            }
            // Re-read the mood once the celebration is over.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.celebration + 0.1) { [weak self] in
                self?.objectWillChange.send()
            }

        case "PreCompact":
            if s.isActive { s.activity = "Compacting context…" }

        default:
            break  // SessionStart, SubagentStop: nothing to show yet
        }

        sessions[sid] = s
        refocus()
        announceIfNeeded(old: old, new: s)
        // Claude names a session during its first turn, so look again when turns start and end.
        if s.title.isEmpty || name == "UserPromptSubmit" || name == "Stop" { refreshTitle(of: sid) }
    }

    private func beginTurn(_ s: inout Session) {
        s.turnStart = Date()
        s.turnEnd = nil
        s.toolCount = 0
        if !s.steps.isEmpty && s.steps.allSatisfy({ $0.status == .completed }) { s.steps = [] }
    }

    /// Understands the plan/todo tools of the CLI and the desktop app. Returns true if `tool` was one.
    private func applyPlan(_ tool: String, _ input: [String: Any], _ s: inout Session) -> Bool {
        func status(_ raw: Any?) -> StepStatus {
            switch raw as? String {
            case "in_progress": return .inProgress
            case "completed": return .completed
            default: return .pending
            }
        }
        func steps(from raw: Any?) -> [PlanStep]? {
            guard let items = raw as? [[String: Any]] else { return nil }
            return items.compactMap { item in
                guard let title = (item["content"] as? String) ?? (item["subject"] as? String), !title.isEmpty else { return nil }
                return PlanStep(title: title, status: status(item["status"]))
            }
        }

        if tool == "TodoWrite" {
            if let new = steps(from: input["todos"]) { s.steps = new }
            return true
        }

        if tool == "update_plan" || tool.hasSuffix("__update_plan") {
            if let new = steps(from: input["items"]) { s.steps = new }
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
            if let i = s.steps.firstIndex(where: { $0.taskID == id }) {
                if let raw = input["status"] as? String {
                    if raw == "deleted" { s.steps.remove(at: i); return true }
                    s.steps[i].status = status(raw)
                }
                if let subject = input["subject"] as? String, !subject.isEmpty { s.steps[i].title = subject }
            }
            return true
        }

        return tool == "TaskList" || tool == "TaskGet"
    }

    /// A short human label for a tool call, e.g. "Editing Views.swift".
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        func str(_ key: String) -> String? {
            guard let v = input[key] as? String else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        func clip(_ s: String, _ max: Int) -> String {
            let line = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
            return line.count > max ? String(line.prefix(max - 1)) + "…" : line
        }
        func file(_ key: String = "file_path") -> String {
            str(key).map { ($0 as NSString).lastPathComponent } ?? "a file"
        }

        switch tool {
        case "Bash":
            if let d = str("description") { return clip(d, 64) }
            if let c = str("command") { return "Running " + clip(c, 48) }
            return "Running a command"
        case "Read": return "Reading \(file())"
        case "Edit", "MultiEdit": return "Editing \(file())"
        case "Write": return "Writing \(file())"
        case "NotebookEdit": return "Editing \(file("notebook_path"))"
        case "Grep": return str("pattern").map { "Searching for “\(clip($0, 32))”" } ?? "Searching the code"
        case "Glob": return str("pattern").map { "Finding \(clip($0, 40))" } ?? "Finding files"
        case "WebSearch": return str("query").map { "Searching the web for “\(clip($0, 30))”" } ?? "Searching the web"
        case "WebFetch":
            if let u = str("url"), let host = URL(string: u)?.host { return "Fetching \(host)" }
            return "Fetching a page"
        case "Task", "Agent": return str("description").map { "Agent: \(clip($0, 52))" } ?? "Running an agent"
        case "Skill": return str("skill").map { "Using the \($0) skill" } ?? "Using a skill"
        case "ToolSearch": return "Loading tools"
        default:
            guard tool.hasPrefix("mcp__") else { return tool }
            let parts = tool.components(separatedBy: "__")
            let action = (parts.last ?? tool).replacingOccurrences(of: "_", with: " ")
            var server = parts.count > 2 ? parts[1].replacingOccurrences(of: "_", with: " ") : ""
            if UUID(uuidString: server) != nil { server = "" }  // connector ids aren't readable
            let label = action.prefix(1).uppercased() + action.dropFirst()
            return server.isEmpty ? label : "\(server): \(action)"
        }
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
            guard let marker = text.range(of: "\"customTitle\":", options: .backwards),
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
    /// cloud, otherwise the terminal it was started from.
    func open(_ session: Session) {
        let workspace = NSWorkspace.shared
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

    /// Interrupted turns never send Stop, so quiet sessions are put to bed after a while.
    private func sweep() {
        let now = Date()
        for (id, s) in sessions {
            let quiet = now.timeIntervalSince(s.updatedAt)
            var next = s
            switch s.phase {
            case .thinking where quiet > 10 * 60: next.setPhase(.idle)
            case .working where quiet > 45 * 60: next.setPhase(.idle)
            case .waiting where quiet > 12 * 3600: next.setPhase(.idle)
            case .done where quiet > 20 * 60: next.setPhase(.idle)
            case .idle where quiet > 6 * 3600:
                sessions[id] = nil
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
            if let s = primary { open(s) }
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

    /// Width of the two-glyph bubble (Clawd and a status glyph) on this display.
    var bubbleWidth: CGFloat { BandRow.bubbleWidth(scale: metrics.scale, counts: !inMenuBar) }

    /// Width of the name that scrolls through when the island turns to another session.
    var bannerWidth: CGFloat { inMenuBar ? 120 : 150 }

    var pillWidth: CGFloat {
        guard mode == .compact else {
            return inMenuBar ? Self.panelWidth : max(Self.panelWidth, reservedWidth + 240)
        }
        let extra = banner == nil ? 0 : bannerWidth + 8
        if inMenuBar || placement == .beside { return bubbleWidth + extra }
        return BandRow.wings + reservedWidth + extra
    }

    /// Where the pill's centre sits relative to the island's centre (or, in a menu bar, its slot).
    var pillOffsetX: CGFloat {
        if inMenuBar {
            return -(pillWidth - bubbleWidth) / 2  // grows leftwards, keeping its right edge in the slot
        }
        guard mode == .compact else { return 0 }
        if placement == .beside { return -(system.left + Self.bubbleGap + pillWidth / 2) }
        return (pillWidth - BandRow.wings - reservedWidth) / 2  // any extra goes to the right of the camera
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
            ]
            if let path = e["path"] as? String, let data = try? JSONSerialization.data(withJSONObject: stats) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        default:
            break
        }
    }
}

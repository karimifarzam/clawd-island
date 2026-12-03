import AppKit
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

// MARK: - Island model

/// How far the system's own island currently reaches to each side of the camera, in points.
/// At rest that is half the cutout; with a Live Activity showing it is wider.
struct SystemIsland: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
}

@MainActor
final class IslandModel: ObservableObject {
    enum Mode: Equatable { case compact, peek, full }

    @Published private(set) var sessions: [String: Session] = [:]
    @Published var hovering = false
    @Published var pinned = false
    @Published private(set) var peeking = false
    @Published var metrics = IslandMetrics()
    @Published var system = SystemIsland()
    @Published var announce: Bool = UserDefaults.standard.object(forKey: "announce") as? Bool ?? true {
        didSet { UserDefaults.standard.set(announce, forKey: "announce") }
    }

    /// Laid-out size of the pill, reported by the view; used for hover hit-testing.
    var pillSize: CGSize = .zero
    /// Pointer events seen by the global monitor (diagnostics only).
    var pointerEvents = 0
    /// Lets a test pretend the system's island is a given width for a while.
    var systemHeldUntil = Date.distantPast
    /// Control messages for the iPhone bridge (`_Phone…`) are passed on to it.
    var phoneControl: ((String, [String: Any]) -> Void)?
    /// Lets a test place a pretend pointer, in screen coordinates.
    var simulatePointer: ((CGPoint) -> Void)?

    private var peekWork: DispatchWorkItem?

    init() {
        scheduleHousekeeping()
    }

    var mode: Mode {
        if hovering || pinned { return .full }
        return peeking ? .peek : .compact
    }

    enum Placement: Equatable { case inside, beside }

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

    /// Where the pill's centre sits relative to the camera.
    var pillOffsetX: CGFloat {
        guard mode == .compact, placement == .beside else { return 0 }
        return -(system.left + Self.bubbleGap + BandRow.bubbleWidth / 2)
    }

    static let bubbleGap: CGFloat = 6

    /// Live sessions, most deserving of attention first.
    var ordered: [Session] {
        sessions.values
            .filter { $0.phase != .idle }
            .sorted { a, b in
                a.phase.rawValue != b.phase.rawValue ? a.phase.rawValue > b.phase.rawValue : a.updatedAt > b.updatedAt
            }
    }

    var primary: Session? { ordered.first }
    var others: [Session] { Array(ordered.dropFirst().prefix(3)) }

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

    /// How long Clawd jumps for joy when a turn finishes.
    static let celebration: TimeInterval = 4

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
            return
        }

        let old = sessions[sid]
        var s = old ?? Session(id: sid)
        if let cwd = e["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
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
        announceIfNeeded(old: old, new: s)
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

    // MARK: Announcements (the island briefly opens itself for news)

    private func announceIfNeeded(old: Session?, new: Session) {
        guard announce, primary?.id == new.id else { return }
        let oldPhase = old?.phase ?? .idle
        if new.phase != oldPhase {
            switch new.phase {
            case .waiting: peek(for: 8)
            case .done: peek(for: 5)
            default: break
            }
        } else if new.isActive, new.total > 0,
                  new.currentIndex != old?.currentIndex || new.total != old?.total {
            peek(for: 3.5)
        }
    }

    func peek(for seconds: TimeInterval) {
        peekWork?.cancel()
        peeking = true
        let work = DispatchWorkItem { [weak self] in self?.peeking = false }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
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
    }

    // MARK: Control messages (testing and scripting, sent over the same socket)

    private func handleControl(_ name: String, _ e: [String: Any]) {
        switch name {
        case "_Pin":
            pinned = e["value"] as? Bool ?? !pinned
        case "_Peek":
            peek(for: e["seconds"] as? Double ?? 3)
        case "_Clear":
            sessions = [:]
        case "_System":
            if let left = e["left"] as? Double, let right = e["right"] as? Double {
                systemHeldUntil = Date().addingTimeInterval(e["seconds"] as? Double ?? 5)
                system = SystemIsland(left: left, right: right)
            }
        case "_Pointer":
            if let x = e["x"] as? Double, let y = e["y"] as? Double { simulatePointer?(CGPoint(x: x, y: y)) }
        case "_Stats":
            let stats: [String: Any] = [
                "pointerEvents": pointerEvents, "hovering": hovering, "pinned": pinned,
                "sessions": sessions.count, "pill": [pillSize.width, pillSize.height],
                "mode": "\(mode)", "centerX": metrics.centerX, "top": metrics.screenFrame.maxY - metrics.topInset,
                "placement": "\(placement)", "system": [system.left, system.right], "offsetX": pillOffsetX,
            ]
            if let path = e["path"] as? String, let data = try? JSONSerialization.data(withJSONObject: stats) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        case "_Quit":
            NSApp.terminate(nil)
        default:
            if name.hasPrefix("_Phone") { phoneControl?(name, e) }
        }
    }}

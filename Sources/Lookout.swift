import Foundation
import SQLite3

/// What the agents' own records say, beyond what their hooks report.
struct Sightings: Equatable, Sendable {
    /// Sessions open or at work, whether or not a hook has reported them.
    var sessions: [Session] = []
    /// Each session's name, by its id.
    var titles: [String: String] = [:]
    /// Those whose name is the last word, and replaces one the island already has.
    var settled: Set<String> = []
    /// Claude Code sessions that say they aren't busy, and since when.
    var quietSince: [String: Date] = [:]
    var coverage: [Coverage] = []
    /// News of the Codex tasks that OpenAI runs, oldest first.
    var signs: [CodexSign] = []
}

/// One line of "What shows up here": an agent, where it runs, and whether it can be seen.
struct Coverage: Equatable, Sendable, Identifiable {
    enum State: String, Sendable { case on, off, never }
    let agent: Agent
    let place: String
    let state: State
    let note: String
    var id: String { agent.rawValue + place }
}

/// Reads, every few seconds, the records that Claude Code, Codex and Antigravity keep on this Mac.
/// Hooks remain the main source, being immediate and detailed. This adds what they leave out: a
/// session's name, a turn stopped by hand, sessions that were open before the island was, and
/// Codex's cloud tasks, which run no hooks at all.
///
/// Everything is read-only, and a file is read again only once it has changed. None of these
/// formats is documented, so whatever can't be understood is passed over.
final class Lookout: @unchecked Sendable {
    /// In front of the id of a Codex cloud task, to tell it from a thread on this Mac.
    static let codexCloud = "codex-cloud-"
    /// The same for one with a cloud environment, which the Codex app opens as a thread of its own.
    static let codexHosted = "codex-hosted-"
    static let interval: TimeInterval = 3

    private let queue = DispatchQueue(label: "clawd.island.lookout", qos: .utility)
    private let report: @Sendable (Sightings) -> Void
    private var timer: DispatchSourceTimer?

    // Only touched on `queue`.
    private var stamps: [String: String] = [:]
    private var codexTitles: [String: String] = [:]
    private var codexTasks: [Session] = []
    private var codexWorks: [String: String] = [:]
    private var hostedTitles: [String: String] = [:]
    private let codexLog = CodexLog()
    private var antigravity: [(session: Session, busy: Bool)] = []
    private var coverage: [Coverage] = []

    init(report: @escaping @Sendable (Sightings) -> Void) {
        self.report = report
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.report(self.look())
        }
        timer.resume()
        self.timer = timer
    }

    private func look() -> Sightings {
        var seen = Sightings()
        claude(&seen)
        codex(&seen)
        antigravity(&seen)
        // Read from the agents' settings, which change once in a blue moon.
        if changed("coverage", Self.settings) { coverage = Self.coverage() }
        seen.coverage = coverage
        return seen
    }

    /// True the first time, and whenever any of the files has been written to since the last time.
    private func changed(_ name: String, _ paths: [String]) -> Bool {
        let stamp = paths.map { path -> String in
            var info = stat()
            guard stat(path, &info) == 0 else { return "-" }
            return "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)/\(info.st_size)"
        }.joined(separator: " ")
        guard stamps[name] != stamp else { return false }
        stamps[name] = stamp
        return true
    }

    // MARK: Claude Code

    /// Every open Claude Code session keeps a small file in ~/.claude/sessions, named after its
    /// process: the session's id, its name, and whether it is busy.
    private func claude(_ seen: inout Sightings) {
        let folder = Paths.home + "/.claude/sessions"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".json") {
            guard let data = FileManager.default.contents(atPath: folder + "/" + name), data.count < 64 << 10,
                  let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = record["sessionId"] as? String, !id.isEmpty,
                  let pid = record["pid"] as? Int, let started = record["startedAt"] as? Double,
                  Self.isRunning(pid_t(truncatingIfNeeded: pid), since: started / 1000) else { continue }

            let title = (record["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            seen.titles[id] = title
            if record["nameSource"] as? String == "user" { seen.settled.insert(id) }

            let status = record["status"] as? String ?? ""
            let since = Date(timeIntervalSince1970: (record["statusUpdatedAt"] as? Double ?? started) / 1000)
            if status == "idle" { seen.quietSince[id] = since }

            // Sessions you talk to. One that a script runs shows up by its hooks, if it has any.
            guard record["kind"] as? String ?? "interactive" == "interactive" else { continue }
            var s = Session(id: id)
            s.title = title
            s.cwd = record["cwd"] as? String ?? ""
            s.entrypoint = record["entrypoint"] as? String ?? ""
            s.hostSession = record["hostSessionId"] as? String ?? ""
            s.phase = status == "busy" ? .working : .idle
            if status == "busy" {
                s.activity = "Working"
                s.turnStart = since
            }
            s.phaseSince = since
            s.updatedAt = since
            seen.sessions.append(s)
        }
    }

    /// Whether the process that wrote a session's file is still the one with that number: a crash
    /// leaves the file behind, and macOS hands the number to another process in time.
    private static func isRunning(_ pid: pid_t, since started: Double) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return Double(info.pbi_start_tvsec) <= started + 5
    }

    // MARK: Codex

    private static var codexHome: String {
        let custom = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        return custom.isEmpty ? Paths.home + "/.codex" : custom
    }

    private func codex(_ seen: inout Sightings) {
        let index = Self.codexHome + "/session_index.jsonl"
        if changed("codex index", [index]) { codexTitles = Self.codexNames(index) }
        seen.titles.merge(codexTitles) { $1 }
        seen.settled.formUnion(codexTitles.keys)

        let catalog = Self.codexHome + "/sqlite/codex.db"
        if changed("codex catalog", [catalog, catalog + "-wal"]) {
            codexTasks = Self.cloudTasks(catalog)
            codexWorks = Self.workNames(catalog)
        }
        seen.signs = codexLog.signs(works: codexWorks)
        let state = Self.codexHome + "/.codex-global-state.sqlite"
        if changed("codex state", [state, state + "-wal"]) { hostedTitles = Self.hostedNames(state) }
        seen.titles.merge(hostedTitles) { $1 }
        let now = Date()
        // A task the app last saw running hours ago says more about the app than about the task.
        seen.sessions += codexTasks.filter { now.timeIntervalSince($0.updatedAt) < ($0.phase == .done ? 24 : 6) * 3600 }
    }

    /// Thread names, one JSON object per line. A thread that has been renamed has several; the last counts.
    private static func codexNames(_ path: String) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: path), data.count < 16 << 20 else { return [:] }
        var names: [String: String] = [:]
        for line in data.split(separator: 0x0A) {
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let id = entry["id"] as? String, let name = entry["thread_name"] as? String, !name.isEmpty else { continue }
            names[id] = name
        }
        return names
    }

    /// The Codex app keeps a catalog of your threads, its cloud ones included. Those are ChatGPT
    /// conversations; the ones it calls Work ("tpp", or "flora") are run by an agent, the rest are
    /// chats and are left alone. A cloud thread's status is 3 while it is at work, and 4 once it has
    /// finished and you haven't read it. That is all it says: not that it needs you, nor its steps.
    private static func cloudTasks(_ path: String) -> [Session] {
        rows(path, """
            SELECT thread_id, display_title, chatgpt_async_status, source_created_at, source_updated_at
            FROM local_thread_catalog
            WHERE source_kind = 'chatgpt' AND conversation_origin IN ('tpp', 'flora')
              AND missing_candidate = 0
              AND (chatgpt_async_status IN (3, 4) OR source_updated_at > unixepoch() - 21600)
            ORDER BY source_updated_at DESC LIMIT 20
            """).compactMap { row in
            guard let id = row[0], UUID(uuidString: id) != nil, let updated = row[4].flatMap(Double.init) else { return nil }
            var s = Session(id: codexCloud + id)
            s.agent = .codex
            s.entrypoint = "cloud"
            s.title = row[1] ?? ""
            s.updatedAt = Date(timeIntervalSince1970: updated)
            s.phaseSince = s.updatedAt
            if row[2] == "3" {
                s.phase = .working
                s.activity = "Working"
            } else if row[2] == "4" {
                s.phase = .done
                s.unseen = true
                s.turnEnd = s.updatedAt
            }
            return s
        }
    }

    /// The names of the plain Work tasks. Any other ChatGPT conversation is a chat.
    private static func workNames(_ path: String) -> [String: String] {
        let found = rows(path, """
            SELECT thread_id, display_title FROM local_thread_catalog
            WHERE source_kind = 'chatgpt' AND conversation_origin IN ('tpp', 'flora')
            ORDER BY source_updated_at DESC LIMIT 200
            """)
        return Dictionary(found.compactMap { row in row[0].map { ($0, row[1] ?? "") } }) { first, _ in first }
    }

    /// What the app calls the tasks that have a cloud environment: how your first message began.
    private static func hostedNames(_ path: String) -> [String: String] {
        var names: [String: String] = [:]
        for row in rows(path, "SELECT value FROM settings WHERE key = 'thread-descriptions-v1'") {
            guard let all = (try? JSONSerialization.jsonObject(with: Data((row[0] ?? "").utf8))) as? [String: Any] else { continue }
            for (id, name) in all where CodexLog.isHosted(id) {
                let line = (name as? String ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                names[codexHosted + id] = line.count > 60 ? String(line.prefix(59)) + "…" : line
            }
        }
        return names
    }

    // MARK: Antigravity

    private func antigravity(_ seen: inout Sightings) {
        let summaries = Paths.home + "/.gemini/antigravity/conversation_summaries.db"
        if changed("antigravity", [summaries, summaries + "-wal"]) { antigravity = Self.conversations(summaries) }
        let now = Date()
        for (session, busy) in antigravity {
            seen.titles[session.id] = session.title
            seen.settled.insert(session.id)
            if busy, now.timeIntervalSince(session.updatedAt) < 3600 { seen.sessions.append(session) }
        }
    }

    private static func conversations(_ path: String) -> [(session: Session, busy: Bool)] {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return rows(path, """
            SELECT conversation_id, title, status, last_modified_time, workspace_uris
            FROM conversation_summaries
            WHERE parent_conversation_id = '' AND killed = 0
            ORDER BY last_modified_time DESC LIMIT 40
            """).compactMap { row in
            guard let id = row[0], !id.isEmpty else { return nil }
            var s = Session(id: id)
            s.agent = .antigravity
            s.title = row[1] ?? ""
            // "2026-12-06 02:01:23.399366+00:00"; the formatter takes milliseconds at most.
            let stamp = (row[3] ?? "").replacingOccurrences(of: " ", with: "T")
                .replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
            s.updatedAt = dates.date(from: stamp) ?? .distantPast
            s.phaseSince = s.updatedAt
            if let list = try? JSONSerialization.jsonObject(with: Data((row[4] ?? "").utf8)) as? [String],
               let first = list.first, let url = URL(string: first), url.isFileURL { s.cwd = url.path }
            let busy = ["CASCADE_RUN_STATUS_RUNNING", "CASCADE_RUN_STATUS_BUSY"].contains(row[2] ?? "")
            if busy {
                s.phase = .working
                s.activity = "Working"
            }
            return (s, busy)
        }
    }

    // MARK: Reading another app's database

    /// The rows of a query, each column as text. None if the database isn't there, is busy, or
    /// doesn't look the way it is expected to.
    private static func rows(_ path: String, _ query: String) -> [[String?]] {
        guard FileManager.default.fileExists(atPath: path),
              let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return [] }
        // Read-only needs the database's shared-memory file, which goes when its app quits. Nothing
        // writes to it then, so it can be read as it lies.
        for mode in ["mode=ro", "immutable=1"] {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2("file:\(escaped)?\(mode)", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { continue }
            sqlite3_busy_timeout(db, 250)
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { continue }
            var found: [[String?]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                found.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) }
                })
            }
            return found
        }
        return []
    }

    // MARK: What can be seen

    private static var settings: [String] {
        [Paths.home + "/.claude/settings.json", Paths.home + "/.claude/clawd-relay/config.json",
         codexHome + "/hooks.json", Paths.home + "/Library/Logs/com.openai.codex", Paths.home + "/.gemini/config/hooks.json"]
    }

    private static func coverage() -> [Coverage] {
        func hooked(_ path: String) -> Bool {
            FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self).contains("clawd-hook") } ?? false
        }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
        let install = "Not connected. Run install.sh again."

        let claude = hooked(Paths.home + "/.claude/settings.json")
        let relay = exists(Paths.home + "/.claude/clawd-relay/config.json")
        let codex = hooked(codexHome + "/hooks.json")
        let log = CodexLog().exists
        let antigravity = hooked(Paths.home + "/.gemini/config/hooks.json")
        return [
            Coverage(agent: .claude, place: "This Mac", state: claude ? .on : .off, note: claude ? "Every session, step by step." : install),
            Coverage(agent: .claude, place: "Cloud", state: relay ? .on : .off,
                     note: relay ? "Sessions in an environment that has your relay’s setup script." : "Set up the relay to see these. Its README says how."),
            Coverage(agent: .codex, place: "This Mac", state: codex ? .on : .off,
                     note: codex ? "Every session, once you’ve trusted the hooks in Codex." : install),
            Coverage(agent: .codex, place: "Cloud", state: log ? .on : .off,
                     note: log ? "What you start in the Codex app, Work on this Mac included: working, finished or waiting for you, without its steps." : "Needs the Codex app on this Mac."),
            Coverage(agent: .antigravity, place: "This Mac", state: antigravity ? .on : .off,
                     note: antigravity ? "Every conversation, step by step. It can’t say when it’s waiting for permission." : install),
            Coverage(agent: .antigravity, place: "Remote", state: .never, note: "Can’t be shown. Google runs these where your Mac can’t see them."),
        ]
    }
}

import Foundation

/// One thing the Codex app's log says about a task that OpenAI runs.
struct CodexSign: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case started, alive, ended, stopped, seen
        case asked(permission: Bool)
    }
    /// The task's session id on the island: the app's own, with `Lookout.codexCloud` or `codexHosted` in front.
    let id: String
    let kind: Kind
    let date: Date
    var title = ""
}

/// Follows the log of the Codex app (~/Library/Logs/com.openai.codex) for the tasks that run no hooks.
///
/// Codex's own engine runs hooks. But what the app calls Work, and everything in its cloud, is run
/// from OpenAI's side, even when it uses this Mac: the engine here only carries out commands. The
/// app does log when such a task starts, asks for something and ends. There are two kinds:
///
/// - Tasks with a cloud environment. They also log each stretch of reasoning, several a minute, so
///   one that goes silent while you look at it has ended. That matters because the end itself is
///   logged only when another app is in front.
/// - Plain Work tasks, which are ChatGPT conversations. They log their start and their end, and
///   nothing in between. Ordinary chats look the same, so a sign counts only once Codex's catalog
///   says that the conversation is Work.
///
/// Used on one queue only.
final class CodexLog {
    private let root: String
    private var offsets: [String: UInt64] = [:]
    /// Signs of conversations the catalog doesn't know yet.
    private var pending: [CodexSign] = []
    private var askedAt: [String: Date] = [:]
    private var first = true

    init(root: String = Paths.home + "/Library/Logs/com.openai.codex") { self.root = root }

    var exists: Bool { FileManager.default.fileExists(atPath: root) }

    /// What has been logged since the last time, oldest first. `works` has the names of the plain
    /// Work tasks, by their id.
    func signs(works: [String: String], now: Date = Date()) -> [CodexSign] {
        var fresh: [CodexSign] = []
        for path in files(now) { fresh += read(path, now).compactMap(Self.sign) }
        // At launch, only what may still be going on.
        if first { fresh.removeAll { now.timeIntervalSince($0.date) > 600 } }
        first = false

        var out: [CodexSign] = []
        var waiting: [CodexSign] = []
        for var sign in (pending + fresh).sorted(by: { $0.date < $1.date }) {
            if sign.id.hasPrefix(Lookout.codexCloud) {
                guard let title = works[String(sign.id.dropFirst(Lookout.codexCloud.count))] else {
                    if now.timeIntervalSince(sign.date) < 120 { waiting.append(sign) }
                    continue
                }
                sign.title = title
                // The app also fetches a task again the moment it asks for something.
                if sign.kind == .ended, let asked = askedAt[sign.id], sign.date.timeIntervalSince(asked) < 5 { continue }
            }
            if case .asked = sign.kind { askedAt[sign.id] = sign.date }
            out.append(sign)
        }
        pending = waiting
        return out
    }

    /// The logs of the day, which are kept by UTC date, and for a while those of the day before.
    private func files(_ now: Date) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let days = Set([now, now.addingTimeInterval(-600)].map { day -> String in
            let d = calendar.dateComponents([.year, .month, .day], from: day)
            return String(format: "%@/%04d/%02d/%02d", root, d.year!, d.month!, d.day!)
        })
        let found = days.flatMap { day in
            ((try? FileManager.default.contentsOfDirectory(atPath: day)) ?? []).filter { $0.hasSuffix(".log") }.map { day + "/" + $0 }
        }
        offsets = offsets.filter { found.contains($0.key) }
        return found
    }

    /// The whole lines added to a file since it was last read.
    private func read(_ path: String, _ now: Date) -> [Substring] {
        var info = stat()
        guard stat(path, &info) == 0 else { return [] }
        let size = UInt64(info.st_size)
        // At launch, a file that has been quiet for a while has no news.
        if first, now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) > 600 {
            offsets[path] = size
            return []
        }
        let limit: UInt64 = 4 << 20
        var start = offsets[path] ?? (first && size > limit ? size - limit : 0)
        if start > size { start = 0 }  // written anew
        guard size > start, let file = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: start)) != nil,
              let data = try? file.read(upToCount: Int(min(size - start, limit))),
              let end = data.lastIndex(of: 0x0A) else { return [] }
        offsets[path] = start + UInt64(end - data.startIndex) + 1
        return String(decoding: data[data.startIndex...end], as: UTF8.self).split(separator: "\n")
    }

    // MARK: Reading a line

    static func sign(_ line: Substring) -> CodexSign? {
        func has(_ text: String) -> Bool { line.contains(text) }
        let kind: CodexSign.Kind
        let plain: Bool
        var id: String?
        if has("Reasoning summary item completed") {
            (kind, plain, id) = (.alive, false, value("threadId", line))
        } else if has("turn-start config resolved") {
            (kind, plain, id) = (.started, false, value("conversationId", line))
        } else if has("[desktop-notifications] received turn-complete") {
            (kind, plain, id) = (.ended, false, value("conversationId", line))
        } else if has("method=turn/interrupt"), has("errorCode=null") {
            (kind, plain, id) = (.stopped, false, value("conversationId", line))
        } else if has("thread_stream_view_activity_changed"), has("active=true") {
            (kind, plain, id) = (.seen, false, value("conversationId", line))
        } else if has("[desktop-notifications] forward show"), has("kind=permission") || has("kind=question") {
            kind = .asked(permission: has("kind=permission"))
            plain = has("notificationId=work-")
            // The id is somewhere inside the notification's own.
            id = line.matches(of: anyID).map { String($0.output) }.first(where: isHosted)
        } else if has("browser sidebar owner sync"), has("conversationId=client-new-thread:") {
            // A conversation of its own has just been made for what you typed.
            (kind, plain) = (.started, true)
            id = value("ownerRoutePath", line).map { String($0.split(separator: "/").last ?? "") }
        } else if has("chatgpt_conversation_refetch_completed"), has("reason=explicit_update") {
            (kind, plain, id) = (.ended, true, value("conversationId", line))
        } else if has("chatgpt_conversation_update_ignored"), has("updateType=refetch") {
            (kind, plain, id) = (.ended, true, value("conversationId", line))
        } else if has("IAB_LIFECYCLE captured session route") {
            (kind, plain, id) = (.seen, true, value("conversationId", line))
        } else {
            return nil
        }
        guard let id, isHosted(id), let stamp = line.split(separator: " ", maxSplits: 1).first,
              let date = try? Date(String(stamp), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else { return nil }
        // Going back to a conversation looks the same as making it, but its id has the time it was made.
        if plain, kind == .started, abs(date.timeIntervalSince(made(id))) > 60 { return nil }
        return CodexSign(id: (plain ? Lookout.codexCloud : Lookout.codexHosted) + id, kind: kind, date: date)
    }

    private static func value(_ key: String, _ line: Substring) -> String? {
        guard let at = line.range(of: " " + key + "=") else { return nil }
        return String(line[at.upperBound...].prefix { $0 != " " })
    }

    nonisolated(unsafe) private static let anyID = #/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/#

    /// OpenAI's ids for what it runs are UUIDs of version 8; those of Codex's engine here, whose
    /// hooks report them, are of version 7.
    static func isHosted(_ id: String) -> Bool {
        UUID(uuidString: id) != nil && id.dropFirst(14).first == "8"
    }

    private static func made(_ id: String) -> Date {
        Date(timeIntervalSince1970: Double(UInt32(id.prefix(8), radix: 16) ?? 0))
    }
}

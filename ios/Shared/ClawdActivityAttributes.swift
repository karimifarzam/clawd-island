import ActivityKit
import Foundation

/// What the iPhone's Live Activity shows. The Mac sends this as the `content-state` of each
/// push, so the property names here are the wire format — keep them in step with
/// `PhoneState` in the Mac app (Sources/PhoneBridge.swift).
///
/// Times are plain Unix seconds, not `Date`: the system decodes pushed JSON with its default
/// strategies, which would read a `Date` as seconds since 2001.
struct ClawdActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "thinking", "working", "waiting" or "done" during a turn; "resting" between turns,
        /// when the figure stays in the island on its own.
        var phase: String
        /// The step in flight, or what the agent is doing right now.
        var headline: String
        /// A second line: the current tool call, or how the turn went.
        var detail: String
        /// The folder the agent is working in.
        var project: String
        var stepsDone: Int
        var stepsTotal: Int
        /// When the turn began, in Unix seconds (0 if unknown).
        var startedAt: Double
        /// How long the turn took, in seconds, once it has finished (0 while running).
        var finishedAfter: Double
        /// Counts up with every update, so Clawd can change pose between them.
        var beat: Int
        /// Where a tap goes when this is the only session open: the session on claude.ai
        /// (https://claude.ai/code/<id>) for a cloud session, or https://claude.ai/code for one
        /// on the Mac. Missing with more than one open, and for Codex and Antigravity.
        var link: String? = nil
        /// Whose session it is: "claude", "codex" or "antigravity". Each has its own figure.
        /// Missing from older Macs' pushes, which only knew Claude.
        var agent: String? = nil
        /// Every session open on the Mac, most pressing first, for the app to list. Missing from
        /// older Macs' pushes, and from the pairing hello and the Mac's test.
        var sessions: [SessionSummary]? = nil
        /// How many more sessions are open than there was room to list.
        var moreSessions: Int? = nil
        /// When the Mac sent this, in Unix seconds.
        var sentAt: Double? = nil
    }

    /// The Mac this activity is reporting from.
    var machine: String
    /// Where on your relay the app reports back to the Mac (its pairing code, after iOS has
    /// replaced it). Missing from a Mac without a relay, and from older Macs.
    var reply: String? = nil
}

extension ClawdActivityAttributes.ContentState {
    enum Phase: String {
        case thinking, working, waiting, done, resting
    }

    var kind: Phase { Phase(rawValue: phase) ?? .working }

    enum Agent: String {
        case claude, codex, antigravity

        var name: String {
            switch self {
            case .claude: return "Claude"
            case .codex: return "Codex"
            case .antigravity: return "Antigravity"
            }
        }
    }

    /// Whose session this is. Claude's, unless the Mac says otherwise.
    var who: Agent { agent.flatMap(Agent.init(rawValue:)) ?? .claude }

    /// 0…1 across the plan, counting the step in flight as half done. Nil without a plan.
    var progress: Double? {
        guard stepsTotal > 0 else { return nil }
        if kind == .done && stepsDone >= stepsTotal { return 1 }
        let inFlight = stepsDone < stepsTotal ? 0.5 : 0
        return min(1, (Double(stepsDone) + inFlight) / Double(stepsTotal))
    }

    var stepLabel: String { "\(min(stepsDone + 1, max(stepsTotal, 1)))/\(stepsTotal)" }

    var startDate: Date? { startedAt > 0 ? Date(timeIntervalSince1970: startedAt) : nil }

    var durationText: String {
        let s = max(0, Int(finishedAfter.rounded()))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    /// What the activity opens when tapped. With more than one session open, or none at work, the
    /// app, on its list of sessions. With just the one, that session: a tap can only open this app,
    /// so the link rides along in a clawdisland:// URL and the app passes it on (see `ClawdIslandApp`).
    var tapURL: URL {
        guard kind != .resting, openSessions <= 1,
              let link, let target = URL(string: link), Self.isSessionLink(target) else { return Self.sessionsURL }
        var url = URLComponents()
        url.scheme = Self.scheme
        url.host = "open"
        url.queryItems = [URLQueryItem(name: "to", value: target.absoluteString)]
        return url.url ?? Self.sessionsURL
    }

    static let scheme = "clawdisland"

    /// Only Claude Code on claude.ai, or one session there, is ever opened from a tap.
    static func isSessionLink(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "claude.ai", url.query == nil, url.fragment == nil,
              url.user == nil, url.port == nil else { return false }
        if url.path == "/code" { return true }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].isEmpty, parts[1] == "code" else { return false }
        let id = parts[2]
        guard let prefix = ["cse_", "session_"].first(where: { id.hasPrefix($0) }) else { return false }
        let rest = id.dropFirst(prefix.count)
        return !rest.isEmpty && id.count <= 100
            && rest.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    static let preview = Self(
        phase: "working", headline: "Fix the date parser", detail: "Editing DateParser.swift",
        project: "my-app", stepsDone: 1, stepsTotal: 5,
        startedAt: Date().timeIntervalSince1970 - 42, finishedAfter: 0, beat: 0)
}

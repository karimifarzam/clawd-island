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
        /// "thinking", "working", "waiting" or "done".
        var phase: String
        /// The step in flight, or what Claude is doing right now.
        var headline: String
        /// A second line: the current tool call, or how the turn went.
        var detail: String
        /// The folder Claude is working in.
        var project: String
        var stepsDone: Int
        var stepsTotal: Int
        /// When the turn began, in Unix seconds (0 if unknown).
        var startedAt: Double
        /// How long the turn took, in seconds, once it has finished (0 while running).
        var finishedAfter: Double
        /// Counts up with every update, so Clawd can change pose between them.
        var beat: Int
    }

    /// The Mac this activity is reporting from.
    var machine: String
}

extension ClawdActivityAttributes.ContentState {
    enum Phase: String {
        case thinking, working, waiting, done
    }

    var kind: Phase { Phase(rawValue: phase) ?? .working }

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

    static let preview = Self(
        phase: "working", headline: "Fix the date parser", detail: "Editing DateParser.swift",
        project: "my-app", stepsDone: 1, stepsTotal: 5,
        startedAt: Date().timeIntervalSince1970 - 42, finishedAfter: 0, beat: 0)
}

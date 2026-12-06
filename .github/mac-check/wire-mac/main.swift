// Temporary check: fills the session store with ten sessions, long names and long plans
// included, and checks the phone's push fits in Apple's 4 KB, sheds sensibly, and doesn't treat
// thinking/working churn as news. Writes the content-state for the iPhone-side decode check.
import AppKit

enum Paths {
    static let dir = NSTemporaryDirectory() + "clawd-wire-check"
    static let socket = dir + "/island.sock"
    static let hook = dir + "/clawd-hook"
}

nonisolated(unsafe) var failures = 0

func check(_ ok: Bool, _ what: String) {
    print(ok ? "PASS  \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

MainActor.assumeIsolated {
    let store = SessionStore()
    let long = String(repeating: "Refactor the authentication middleware ", count: 3)
    func sid(_ i: Int) -> String { "0000000\(i)-aaaa-bbbb-cccc-1234567890a\(i)" }
    for i in 0..<10 {
        let env: [String: Any] = i == 9 ? ["remote": "session_01ABCdefGHI\(i)"] : (i == 8 ? ["agent": "codex"] : [:])
        store.handle(["hook_event_name": "UserPromptSubmit", "session_id": sid(i),
                      "cwd": "/Users/me/src/project-\(i)-with-a-rather-long-folder-name", "_env": env])
        let todos: [[String: Any]] = (0..<12).map { n in
            ["content": "Step \(n): \(long)", "status": n < i ? "completed" : (n == i ? "in_progress" : "pending")]
        }
        store.handle(["hook_event_name": "PreToolUse", "session_id": sid(i), "tool_name": "TodoWrite",
                      "tool_input": ["todos": todos], "_env": env])
        store.handle(["hook_event_name": "PreToolUse", "session_id": sid(i), "tool_name": "Bash",
                      "tool_input": ["command": "swift test \(long)"], "_env": env])
    }
    store.handle(["hook_event_name": "Notification", "session_id": sid(3), "notification_type": "permission_prompt",
                  "message": "Claude needs your permission to use Bash"])
    store.handle(["hook_event_name": "Stop", "session_id": sid(5)])

    let digest = PhoneSession.digest(of: store)
    check(digest.listed.count == 8 && digest.more == 2, "lists eight sessions and counts two more (\(digest.listed.count) + \(digest.more))")
    check(digest.listed.first?.phase == "waiting", "the one that needs you comes first")
    check(digest.listed.allSatisfy { $0.stepTitles.count <= 6 && $0.stepTitles.allSatisfy { $0.count <= 40 } },
          "at most six steps each, titles cut to 40")
    let s3 = digest.listed.first { $0.id.hasSuffix("90a3") }
    check(s3?.firstStep == 2 && s3?.stepMarks == "cipppp",
          "plan window starts one before the step in flight (\(s3?.firstStep ?? -1), \(s3?.stepMarks ?? ""))")
    check(digest.listed.first { $0.id.hasSuffix("90a9") }?.link == "https://claude.ai/code/session_01ABCdefGHI9",
          "a cloud session carries its claude.ai link")
    check(digest.listed.first { $0.id.hasSuffix("90a8") }?.agent == .codex, "a Codex session says so")

    var state = PhoneState(store.steady!)
    state.sessions = digest.listed
    state.moreSessions = digest.more
    func body(_ s: PhoneState) -> Data {
        let aps: [String: Any] = [
            "timestamp": 1_800_000_000, "event": "start", "content-state": s.json(beat: 12345),
            "attributes-type": "ClawdActivityAttributes", "attributes": ["machine": "Someone’s MacBook Pro (2)"],
            "input-push-channel": "dHdlbnR5LWZvdXItYnl0ZXMtY2hhbm5lbA==", "stale-date": 1_800_001_200,
            "alert": ["title": "Claude needs you", "body": String(repeating: "x", count: 140), "sound": "default"]]
        return try! JSONSerialization.data(withJSONObject: ["aps": aps])
    }
    let before = body(state).count
    var fitted = state
    while body(fitted).count > 4096, fitted.shed() {}
    let after = body(fitted).count
    print("start push: \(before) bytes with everything, \(after) bytes sent; \(fitted.sessions!.count) sessions listed, "
          + "\(fitted.sessions!.filter { !$0.stepTitles.isEmpty }.count) with steps, \(fitted.moreSessions) more")
    check(after <= 4096, "the push fits in 4 KB")
    check(fitted.sessions!.first?.phase == "waiting", "shedding keeps the most pressing session")
    check(fitted.sessions!.first?.stepTitles.isEmpty == false, "and its plan")
    check(fitted.sessions!.count + fitted.moreSessions == 10, "every session is listed or counted")

    // A tool call flips thinking and working: that alone isn't news.
    let milestones = state.milestones
    store.handle(["hook_event_name": "PostToolUse", "session_id": sid(6), "tool_name": "Bash", "tool_input": [:]])
    store.handle(["hook_event_name": "PreToolUse", "session_id": sid(6), "tool_name": "Read", "tool_input": ["file_path": "/tmp/a.swift"]])
    var next = state
    next.sessions = PhoneSession.digest(of: store).listed
    check(next.milestones == milestones, "a tool call in another session isn't news")
    store.handle(["hook_event_name": "Stop", "session_id": sid(6)])
    next.sessions = PhoneSession.digest(of: store).listed
    check(next.milestones != milestones, "another session finishing is news")

    // The pushes, for the iPhone side to decode.
    let out = CommandLine.arguments[1]
    var small = state
    small.sessions = Array(digest.listed.prefix(4))
    small.moreSessions = 0
    try! JSONSerialization.data(withJSONObject: fitted.json(beat: 3)).write(to: URL(fileURLWithPath: out + "/full.json"))
    try! JSONSerialization.data(withJSONObject: small.json(beat: 3), options: [.prettyPrinted, .sortedKeys])
        .write(to: URL(fileURLWithPath: out + "/small.json"))
    exit(failures == 0 ? 0 : 1)
}

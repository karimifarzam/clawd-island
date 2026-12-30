#!/bin/bash
# What the Mac app would send for plans of various sizes, from real events, cut down as a push is.
set -euo pipefail
T=$(mktemp -d); cp Sources/*.swift "$T/"
python3 - "$T/main.swift" <<'PY'
import sys
s = open(sys.argv[1]).read(); s = s[:s.index("signal(SIGPIPE")]
s += '''
@MainActor func trial(_ sessions: Int, _ steps: Int, _ at: Int, _ length: Int) -> [String] {
    let store = SessionStore()
    for n in 0..<sessions {
        let env: [String: Any] = ["agent": "claude", "entry": "cloud", "remote": "session_01ABCDEFGHIJKLMNOPQRS\\(n)"]
        func send(_ e: [String: Any]) { store.handle(e.merging(["session_id": "session-\\(n)", "cwd": "/tmp/project-\\(n)", "_env": env]) { a, _ in a }) }
        send(["hook_event_name": "UserPromptSubmit"])
        let todos = (0..<steps).map { i in ["content": String("\\(i) " + String(repeating: "é/task ", count: 30)).prefix(length).description,
                                            "status": i < at ? "completed" : i == at ? "in_progress" : "pending"] }
        send(["hook_event_name": "PreToolUse", "tool_name": "TodoWrite", "tool_input": ["todos": todos]])
    }
    var state = PhoneState(store.sessions["session-0"]!)
    let digest = PhoneSession.digest(of: store)
    state.sessions = digest.listed; state.moreSessions = digest.more
    var rounds = 0, size = 0
    while true {
        size = try! JSONSerialization.data(withJSONObject: ["aps": ["timestamp": 1_800_000_000, "event": "update", "content-state": state.json(beat: 1),
                   "alert": ["title": "Claude needs you", "body": "x", "sound": "default"]]]).count
        if size <= PhoneBridge.payloadLimit || !state.shed(size - PhoneBridge.payloadLimit) { break }
        rounds += 1
    }
    var bad: [String] = []
    if size > PhoneBridge.payloadLimit { bad.append("too big: \\(size)") }
    if rounds > 40 { bad.append("\\(rounds) rounds") }
    for x in state.sessions! where !x.stepTitles.isEmpty {
        if x.stepTitles.count != x.stepMarks.count { bad.append("marks and titles differ") }
        let i = Array(x.stepMarks).firstIndex(of: "i")
        if at < steps, i == nil || x.firstStep + i! != at { bad.append("the step in flight is missing or misplaced") }
        if !x.stepTitles[0].hasPrefix("\\(x.firstStep) ") { bad.append("first step is \\(x.stepTitles[0].prefix(6)), said \\(x.firstStep)") }
        if x.stepTitles.count < min(steps, 6) { bad.append("fewer than six steps") }
    }
    print(bad.isEmpty ? "ok  " : "FAIL", "\\(sessions) sessions x \\(steps) tasks (at \\(at), \\(length) chars): \\(size) bytes, \\(rounds) rounds, listed",
          state.sessions!.map { "\\($0.stepTitles.count)" }.joined(separator: ","), "more \\(state.moreSessions)", bad.joined(separator: "; "))
    return bad
}
MainActor.assumeIsolated {
    var bad: [String] = []
    for (sessions, steps, at, length) in [(1, 1, 0, 30), (1, 12, 4, 40), (1, 30, 20, 40), (1, 60, 30, 75), (2, 15, 7, 40), (3, 12, 11, 40), (3, 40, 0, 120),
                                          (4, 10, 5, 45), (8, 5, 2, 30), (8, 20, 10, 60), (8, 20, 20, 60), (10, 9, 3, 40), (1, 0, 0, 10)] {
        bad += trial(sessions, steps, at, length)
    }
    exit(bad.isEmpty ? 0 : 1)
}
'''
open(sys.argv[1], "w").write(s)
PY
swiftc -Onone -swift-version 5 -target arm64-apple-macos14.0 "$T"/*.swift -o "$T/check"
"$T/check"

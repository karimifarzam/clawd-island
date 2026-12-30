#!/bin/bash
# What the Mac app would send, from real events handled by its own session store.
set -euo pipefail
T=$(mktemp -d); cp Sources/*.swift "$T/"
python3 - "$T/main.swift" <<'PY'
import sys
s = open(sys.argv[1]).read(); s = s[:s.index("signal(SIGPIPE")]
s += '''
@MainActor func linkFor(_ sessions: [(id: String, agent: String, remote: String)]) -> String {
    let store = SessionStore()
    for x in sessions {
        for name in ["SessionStart", "UserPromptSubmit"] {
            store.handle(["session_id": x.id, "hook_event_name": name, "cwd": "/tmp/" + x.id,
                          "_env": ["agent": x.agent, "entry": x.remote.isEmpty ? "cli" : "cloud", "remote": x.remote]])
        }
    }
    guard let first = store.sessions[sessions[0].id] else { return "no session" }
    var state = PhoneState(first)
    let digest = PhoneSession.digest(of: store)
    state.sessions = digest.listed; state.moreSessions = digest.more
    let json = state.json(beat: 1)
    return "\\((json["sessions"] as! [Any]).count) open, link " + (json["link"] as? String ?? "none")
}
MainActor.assumeIsolated {
    var bad = false
    func expect(_ what: String, _ got: String, _ want: String) {
        print(got == want ? "ok  " : "FAIL", what, "->", got); if got != want { bad = true }
    }
    let cloud = (id: "one", agent: "claude", remote: "cse_abc123"), local = (id: "two", agent: "claude", remote: "")
    let codex = (id: "three", agent: "codex", remote: "")
    expect("one cloud session", linkFor([cloud]), "1 open, link https://claude.ai/code/cse_abc123")
    expect("one local session", linkFor([local]), "1 open, link https://claude.ai/code")
    expect("one Codex session", linkFor([codex]), "1 open, link none")
    expect("two sessions", linkFor([cloud, local]), "2 open, link none")
    expect("three sessions", linkFor([cloud, local, codex]), "3 open, link none")
    exit(bad ? 1 : 0)
}
'''
open(sys.argv[1], "w").write(s)
PY
swiftc -Onone -swift-version 5 -target arm64-apple-macos14.0 "$T"/*.swift -o "$T/check"
"$T/check"

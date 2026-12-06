// Temporary check: decodes the Mac's content-state with the iPhone app's own types.
import Foundation

func check(_ ok: Bool, _ what: String) {
    print(ok ? "PASS  \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}
var failures = 0
typealias State = ClawdActivityAttributes.ContentState
let dir = CommandLine.arguments[1]

for name in ["full", "small"] {
    let data = try! Data(contentsOf: URL(fileURLWithPath: "\(dir)/\(name).json"))
    do {
        let state = try JSONDecoder().decode(State.self, from: data)
        let sessions = state.sessions ?? []
        print("\(name): \(sessions.count) sessions, \(state.moreSessions ?? 0) more, line: \(state.sessionsLine ?? "none"), sentAt \(state.sentAt ?? 0)")
        check(!sessions.isEmpty, "\(name): decodes the list")
        let sorted = sessions.sorted(by: SessionSummary.pressingFirst)
        check(sorted.first?.needsYou == true, "\(name): the one that needs you sorts first")
        for s in sorted.prefix(3) {
            print("  \(s.phase) \(s.who.name) \(s.name) | \(s.headline) | steps \(s.steps.map { "\($0.number)\($0.mark)" }.joined(separator: " ")) | \(s.sessionURL?.absoluteString ?? "-")")
        }
        check(sessions.contains { $0.sessionURL != nil }, "\(name): a cloud session's link is accepted")
    } catch {
        check(false, "\(name): decodes (\(error))")
    }
}

// An older Mac's push, and one with fields this app doesn't understand, still decode.
let old = #"{"phase":"working","headline":"h","detail":"d","project":"p","stepsDone":0,"stepsTotal":0,"startedAt":0,"finishedAfter":0,"beat":1}"#
check((try? JSONDecoder().decode(State.self, from: Data(old.utf8)))?.sessions == nil, "an older Mac's push decodes, with no list")
let odd = #"{"phase":"working","headline":"h","detail":"d","project":"p","stepsDone":0,"stepsTotal":0,"startedAt":0,"finishedAfter":0,"beat":1,"sessions":[{"id":"x","sd":"three","sn":5,"p":"warping","future":true},{}]}"#
let decoded = try? JSONDecoder().decode(State.self, from: Data(odd.utf8))
check(decoded?.sessions?.count == 2, "a list with odd fields still decodes")
check(decoded?.sessionsLine == "2 sessions", "and is counted (\(decoded?.sessionsLine ?? "nil"))")
exit(failures == 0 ? 0 : 1)

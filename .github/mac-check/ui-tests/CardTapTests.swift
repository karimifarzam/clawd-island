// Temporary check: taps the Sessions screen's cards in a simulator. A cloud session's card should
// open the session in Safari (no Claude app here); its plan's bar should only show or fold the
// steps; a Mac session's card should open nothing; a swipe that starts on a card should scroll.
import XCTest

final class CardTapTests: XCTestCase {
    private let out = ProcessInfo.processInfo.environment["CHECK_OUT"] ?? NSTemporaryDirectory()
    private var results: [String] = []
    private var failures = 0

    private func note(_ line: String) {
        print(line)
        results.append(line)
        try? (results.joined(separator: "\n") + "\n").write(toFile: out + "/results.txt", atomically: true, encoding: .utf8)
    }

    private func check(_ ok: Bool, _ what: String) {
        note((ok ? "PASS  " : "FAIL  ") + what)
        if !ok { failures += 1 }
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: out + "/" + name + ".png"))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func save(_ text: String, _ name: String) {
        try? text.write(toFile: out + "/" + name + ".txt", atomically: true, encoding: .utf8)
    }

    private func labelled(_ format: String, _ args: Any...) -> NSPredicate {
        NSPredicate(format: format, argumentArray: args)
    }

    @MainActor func testCards() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        // Five sample sessions. "Fix the date parser" is in the cloud, with its plan open;
        // "api-server" is on the Mac, with no link.
        app.launchArguments = ["-previewStill", "waiting", "-previewAgent", "codex"]
        app.launch()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        func stayedPut() -> Bool { app.state == .runningForeground && safari.state != .runningForeground }

        check(app.staticTexts["Sessions"].waitForExistence(timeout: 30), "the Sessions screen shows the sample sessions")
        sleep(3)
        shoot("1-list")
        save(app.debugDescription, "tree-1-list")

        let cloud = app.buttons.matching(labelled("label CONTAINS %@", "Fix the date parser")).firstMatch
        check(cloud.waitForExistence(timeout: 5), "a cloud session's card is a button")
        guard cloud.exists else { return XCTFail(results.joined(separator: "\n")) }
        note("INFO  the card's label: \(cloud.label)")
        check(app.descendants(matching: .any).matching(labelled("label CONTAINS %@", "Open on claude.ai")).count == 0,
              "the old \"Open on claude.ai\" button is gone")
        check(app.buttons.matching(labelled("label CONTAINS %@", "api-server")).count == 0,
              "a Mac session's card is not a button")

        // The plan's bar, inside the card: by its own label if it is still reachable on its own,
        // otherwise where it sits (142 pt below the card's top on the screenshots).
        let full = cloud.frame
        let barElement = app.descendants(matching: .any).matching(labelled("label BEGINSWITH %@", "Plan: 2 of 5")).firstMatch
        check(barElement.exists, "the plan's bar is still its own control (VoiceOver and UI tests can reach it)")
        func bar() -> XCUICoordinate {
            if barElement.exists && barElement.isHittable { return barElement.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }
            return cloud.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: full.width / 2, dy: 142))
        }
        note("INFO  card at \(full); bar tapped at \(bar().screenPoint) (\(barElement.exists ? "found by label" : "by position"))")

        bar().tap()
        sleep(2)
        check(stayedPut(), "tapping the plan's bar doesn't open claude.ai")
        let folded = cloud.frame
        check(folded.height < full.height - 40, "it folds the steps away (card \(Int(full.height)) → \(Int(folded.height)) pt tall)")
        shoot("2-plan-folded")
        bar().tap()
        sleep(2)
        check(stayedPut(), "tapping it again doesn't open claude.ai either")
        check(abs(cloud.frame.height - full.height) < 2, "and shows the steps again (\(Int(cloud.frame.height)) pt)")
        shoot("3-plan-shown")

        let mac = app.descendants(matching: .any).matching(labelled("label == %@", "api-server")).firstMatch
        check(mac.exists, "the Mac session's card is there")
        if mac.exists {
            mac.tap()
            sleep(3)
            check(stayedPut(), "tapping a Mac session's card opens nothing")
        }

        // A swipe that starts on a cloud card scrolls the list, and opens nothing.
        let top = cloud.frame.minY
        cloud.swipeUp(velocity: .slow)
        sleep(2)
        check(stayedPut(), "a swipe that starts on a cloud card doesn't open it")
        check(cloud.frame.minY < top - 50, "and scrolls the list (card top \(Int(top)) → \(Int(cloud.frame.minY)) pt)")
        app.swipeDown(velocity: .slow)
        sleep(2)
        shoot("4-scrolled-back")

        // Tapped on its title row, then on its list of steps: each opens the session.
        for (name, offset) in [("title", 45.0), ("steps", -40.0)] {
            let frame = cloud.frame
            let y = offset > 0 ? offset : frame.height + offset
            note("INFO  tapping the card's \(name) at \(cloud.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width / 2, dy: y)).screenPoint)")
            cloud.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width / 2, dy: y)).tap()
            let opened = safari.wait(for: .runningForeground, timeout: 20)
            check(opened, "tapping a cloud session's card on its \(name) opens Safari")
            if opened {
                sleep(5)
                shoot("5-safari-from-\(name)")
                let tree = safari.debugDescription
                save(tree, "tree-5-safari-from-\(name)")
                check(tree.contains("claude.ai"), "at claude.ai")
            }
            app.activate()
            check(app.wait(for: .runningForeground, timeout: 15), "back in Clawd Island")
            sleep(3)
        }
        shoot("6-back")

        XCTAssertEqual(failures, 0, results.joined(separator: "\n"))
    }
}

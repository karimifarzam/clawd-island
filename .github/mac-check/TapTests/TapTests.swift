import XCTest

final class TapTests: XCTestCase {
    let app = XCUIApplication()
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }
    func launch() { app.launchArguments = ["-previewStill", "working"]; app.launch(); sleep(4) }
    func card(_ name: String) -> XCUIElement { app.buttons.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }
    func says(_ text: String) -> Bool { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists }

    /// The busy session's card is open to begin with: all twelve tasks. A tap folds it, another opens it.
    func testFoldAndOpen() {
        launch()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fix the date parser'")).firstMatch
        XCTAssertTrue(card.exists, "the card")
        shot("1-open")
        for t in ["Find where dates are parsed", "Fall back to the old parser", "Open a pull request"] { XCTAssertTrue(says(t), t) }
        card.tap(); sleep(1)
        shot("2-folded")
        XCTAssertFalse(says("Open a pull request"), "folded")
        XCTAssertEqual(app.state, .runningForeground)
        card.tap(); sleep(1)
        XCTAssertTrue(says("Open a pull request"), "open again")
        app.swipeUp(); sleep(1); shot("3-open-scrolled")
    }

    /// A session with no plan opens too, and says so; a finished one shows what it did.
    func testOthers() {
        launch()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'api-server'")).firstMatch.tap(); sleep(1)
        XCTAssertTrue(says("made a task list"), "says there is none")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fix the date parser'")).firstMatch.tap(); sleep(1)
        shot("4-no-plan")
        app.swipeUp(); sleep(1)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Write the release notes'")).firstMatch.tap(); sleep(1)
        XCTAssertTrue(says("Draft the notes"), "the finished session's tasks")
        shot("5-finished")
    }

    func testOpenInClaude() {
        safari.terminate()
        launch()
        let open = app.buttons["Open in Claude"].firstMatch
        for _ in 0..<4 where !open.isHittable { app.swipeUp(velocity: .slow) }
        open.tap(); sleep(5)
        shot("6-claude")
        XCTAssertEqual(safari.state, .runningForeground)
    }
}

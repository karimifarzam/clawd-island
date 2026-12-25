import XCTest

final class TapTests: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func check(_ phase: String, expanded: Bool) {
        safari.terminate()
        app.launchArguments = ["-previewStill", phase]
        app.launch()
        sleep(5)
        XCUIDevice.shared.press(.home)
        sleep(4)
        XCTAssertNotEqual(app.state, .runningForeground, "should have left the app")
        shot("\(phase)-\(expanded)-before")
        let island = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.04))
        if expanded {
            island.press(forDuration: 1.5)
            sleep(2)
            shot("\(phase)-\(expanded)-expanded")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.12)).tap()
        } else {
            island.tap()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the tap should open the app")
        sleep(6)  // long enough to be sent on to Safari
        shot("\(phase)-\(expanded)-after")
        XCTAssertEqual(app.state, .runningForeground, "and stay there")
        XCTAssertNotEqual(safari.state, .runningForeground, "not Safari")
        XCTAssertTrue(app.staticTexts["Sessions"].exists, "on the list of sessions")
    }

    func testWorking() { check("working", expanded: false) }
    func testWaiting() { check("waiting", expanded: false) }
    func testResting() { check("resting", expanded: false) }
    func testExpanded() { check("working", expanded: true) }
}

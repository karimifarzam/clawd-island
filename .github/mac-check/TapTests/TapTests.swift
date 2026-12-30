import XCTest

final class TapTests: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func check(_ phase: String, sessions: Int, toClaude: Bool) {
        safari.terminate()
        app.launchArguments = ["-previewStill", phase, "-previewSessions", "\(sessions)"]
        app.launch()
        sleep(4)
        XCUIDevice.shared.press(.home)
        sleep(3)
        shot("\(phase)-\(sessions)-before")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.04)).tap()
        sleep(6)
        shot("\(phase)-\(sessions)-after")
        XCTAssertEqual(safari.state == .runningForeground, toClaude, "Safari in front: \(safari.state.rawValue)")
    }

    func testOne() { check("working", sessions: 1, toClaude: true) }
    func testTwo() { check("working", sessions: 2, toClaude: false) }
    func testFiveWaiting() { check("waiting", sessions: 5, toClaude: false) }
    func testRestingWithOne() { check("resting", sessions: 1, toClaude: false) }
}

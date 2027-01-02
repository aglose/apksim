import XCTest

final class CompanionTests: XCTestCase {
    // On the simulator the named proxy is another handle to the primary app. tests/xcui_launch.py
    // also supplies a second installation of our fixture, with the very same elements in both apps.
    @MainActor
    func testByBundleIdentifier() {
        continueAfterFailure = false
        let primary = XCUIApplication()
        let named = XCUIApplication(bundleIdentifier: "dev.apksim.fixtures.UITestApp")
        let mode = ProcessInfo.processInfo.environment["FIXTURE_COMPANION"]
        let other = mode == nil ? named : XCUIApplication(bundleIdentifier: "dev.apksim.fixtures.Companion")
        if mode == "unknown" {
            other.launch()
            XCTFail("Launched an unregistered application")
            return
        }

        primary.launchArguments = ["--reset"]
        primary.launch()
        let button = primary.buttons["Show Details"]
        XCTAssertEqual(named.state, .runningForeground)
        XCTAssertTrue(named.buttons["Show Details"].exists)
        XCTAssertEqual(named.staticTexts["launches"].label, "Launch 1")
        if mode == "overlap" {
            other.activate()
            XCTFail("Activated a second app without terminating the first")
            return
        }
        named.terminate()
        XCTAssertEqual(primary.state, .notRunning)
        XCTAssertFalse(button.exists)
        guard let mode else { return }

        other.launchEnvironment["FIXTURE_MODE"] = "companion"
        other.launch()
        XCTAssertEqual(other.staticTexts["mode"].label, "Mode: companion")
        XCTAssertEqual(other.staticTexts["launches"].label, "Launch 1")
        XCTAssertEqual(primary.state, .notRunning)
        XCTAssertFalse(named.exists)
        XCTAssertFalse(button.exists)
        XCTAssertFalse(button.isHittable)
        XCTAssertThrowsError(try primary.snapshot())
        if mode == "stale" {
            button.tap()
            XCTFail("Tapped the companion through a primary query")
            return
        }
        primary.terminate()
        XCTAssertTrue(other.buttons["Show Details"].exists)
        other.buttons["Show Details"].tap()
        XCTAssertTrue(other.staticTexts["about"].exists)
        other.terminate()

        named.activate()
        XCTAssertFalse(other.exists)
        XCTAssertTrue(button.exists)
        XCTAssertEqual(primary.staticTexts["mode"].label, "Mode: none")
        XCTAssertEqual(primary.staticTexts["launches"].label, "Launch 2")
        primary.terminate()
        other.launch()
        XCTAssertEqual(other.staticTexts["launches"].label, "Launch 2")
        // Leave the companion running for the harness to check cleanup at the end of the run.
    }
}

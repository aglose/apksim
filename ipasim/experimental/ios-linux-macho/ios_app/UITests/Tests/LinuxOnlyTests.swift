import CoreLocation
import XCTest

/// Assertions about this virtual device, including actions that must fail explicitly.
final class LinuxOnlyTests: FixtureTests {
    @MainActor func testAuditClipping() throws {
        app.launchArguments = ["--check-clipping"]
        app.launch()
        var reported = Set<String>()
        try app.performAccessibilityAudit(for: .hitRegion) { issue in
            if let id = issue.element?.identifier { reported.insert(id) }
            return true
        }
        XCTAssertTrue(reported.contains("outside"))
        XCTAssertFalse(reported.contains("clipped"))
    }

    @MainActor func testRelaunchInPredicate() {
        let target = app!
        var launched = false
        let query = target.buttons.matching(NSPredicate { _, _ in
            if !launched {
                launched = true
                target.launch()
            }
            return true
        })
        XCTAssertFalse(query.firstMatch.exists)
        XCTAssertTrue(launched)
        XCTAssertTrue(target.buttons["Show Details"].exists)
    }

    @MainActor func testDisabledReturn() {
        app.launchArguments = ["--automatic-return"]
        app.launch()
        open("Form")
        app.textFields["name"].tap()
        let key = app.keyboards.buttons["Return"]
        XCTAssertTrue(key.exists)
        XCTAssertFalse(key.isEnabled)
        XCTAssertFalse(key.isHittable)
        key.tap()
        XCTFail("Tapped a disabled Return key")
    }

    @MainActor func testLocationDetails() {
        let device = XCUIDevice.shared
        defer { device.location = nil }
        device.location = XCUILocation(location: CLLocation(latitude: 1, longitude: 2))
        app.launchArguments = ["--watch-location"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1.000000 2.000000"].waitForExistence(timeout: 5))
        let fix = CLLocation(coordinate: CLLocationCoordinate2D(latitude: -12.375, longitude: 130.75),
                             altitude: 35, horizontalAccuracy: 6, verticalAccuracy: 8,
                             course: 172.5, courseAccuracy: 3, speed: 7, speedAccuracy: 0.5, timestamp: Date())
        device.location = XCUILocation(location: fix)
        let position = app.staticTexts["-12.375000 130.750000"]
        let motion = app.staticTexts["motion"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertEqual(motion.label, "35.0 172.5 7.0 6.0 8.0 3.0 0.5")
        app.launch()
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertEqual(motion.label, "35.0 172.5 7.0 6.0 8.0 3.0 0.5")
    }

    @MainActor func testLostFocus() {
        app.launchArguments = ["--disable-after-edit"]
        app.launch()
        open("Form")
        let field = app.textFields["name"]
        field.tap()
        continueAfterFailure = true
        field.typeText("ab")
        XCTAssertEqual(field.value as? String, "a")
    }

    @MainActor func testLogicalKeyScreenshot() {
        open("Form")
        app.textFields["name"].tap()
        _ = app.keyboards.buttons["shift"].screenshot()
    }

    @MainActor private func verifyReset(_ expected: String) {
        let device = XCUIDevice.shared
        defer { device.location = nil }
        device.location = XCUILocation(location: CLLocation(latitude: 1, longitude: 2))
        app.launchArguments = ["--watch-location"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1.000000 2.000000"].waitForExistence(timeout: 5))
        device.location = nil
        XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
        app.launch()
        XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
    }

    @MainActor func testRestoreLocation() { verifyReset("3.000000 4.000000") }
    @MainActor func testClearLocation() { verifyReset("No fix") }

    @MainActor func testVirtualButtons() {
        let device = XCUIDevice.shared
        XCTAssertTrue(device.hasHardwareButton(.home))
        XCTAssertFalse(device.hasHardwareButton(.action))
        XCTAssertFalse(device.hasHardwareButton(.camera))
        XCTAssertEqual(app.state, .runningForeground)
        app.terminate()
        XCTAssertTrue(device.hasHardwareButton(.home))
        XCTAssertFalse(device.hasHardwareButton(.action))
        XCTAssertFalse(device.hasHardwareButton(.camera))
        XCTAssertEqual(app.state, .notRunning)
    }

    // The runner must report the unavailable press by name, even without an app.
    @MainActor func testPressAction() {
        continueAfterFailure = true
        XCUIDevice.shared.press(.action)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor func testPressCamera() {
        continueAfterFailure = true
        app.terminate()
        XCUIDevice.shared.press(.camera)
        XCTAssertEqual(app.state, .notRunning)
    }
}

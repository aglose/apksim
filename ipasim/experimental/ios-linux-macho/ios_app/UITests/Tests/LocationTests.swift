import CoreLocation
import XCTest

final class LocationTests: XCTestCase {
    @MainActor
    func testProxyAndReset() {
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in device.location = nil }
        let fix = CLLocation(coordinate: CLLocationCoordinate2D(latitude: -12.375, longitude: 130.75),
                             altitude: 35, horizontalAccuracy: 5, verticalAccuracy: 8,
                             course: 172.5, speed: 7, timestamp: Date())
        let proxy = XCUILocation(location: fix)
        XCTAssertEqual(proxy.location.coordinate.latitude, -12.375)
        XCTAssertEqual(proxy.location.coordinate.longitude, 130.75)
        XCTAssertEqual(proxy.location.course, 172.5)
        XCTAssertFalse(proxy.debugDescription.isEmpty)

        device.location = proxy
        XCTAssertEqual(XCUIDevice.shared.location?.location.coordinate.latitude, -12.375)
        XCTAssertEqual(device.location?.location.course, 172.5)
        device.location = XCUILocation(location: CLLocation(latitude: 0, longitude: -35))
        XCTAssertEqual(device.location?.location.coordinate.latitude, 0)
        XCTAssertEqual(device.location?.location.coordinate.longitude, -35)
        XCTAssertEqual(proxy.location.coordinate.longitude, 130.75)
        device.location = nil
        XCTAssertNil(XCUIDevice.shared.location)
    }

    @MainActor
    func testLaunchMoveAndRelaunch() {
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in
            app.terminate()
            device.location = nil
            app.resetAuthorizationStatus(for: .location)
        }
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--watch-location"]
        device.location = XCUILocation(location: CLLocation(latitude: 35.123456, longitude: -118.654321))
        app.launch()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let start = app.staticTexts["35.123456 -118.654321"]
        let end = app.staticTexts["-33.875000 151.250000"]
        XCTAssertFalse(start.exists)
        alert.buttons["Allow While Using App"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertFalse(end.exists)

        device.location = XCUILocation(location: CLLocation(latitude: -33.875, longitude: 151.25))
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        XCTAssertFalse(start.exists)
        app.launch()
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        XCTAssertFalse(start.exists)
        device.location = nil
        XCTAssertNil(device.location)
    }
}

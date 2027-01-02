import XCTest

final class DeviceButtonTests: FixtureTests {
    @MainActor
    func testHomeAndCapabilities() {
        let device = XCUIDevice.shared
        let home = device.hasHardwareButton(.home)
        let action = device.hasHardwareButton(.action)
        let camera = device.hasHardwareButton(.camera)
        XCTAssertEqual(app.state, .runningForeground)

        open("Names")
        XCTAssertTrue(app.tabBars.buttons["Names"].isSelected)
        device.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15))
        XCTAssertEqual(device.hasHardwareButton(.home), home)
        XCTAssertEqual(device.hasHardwareButton(.action), action)
        XCTAssertEqual(device.hasHardwareButton(.camera), camera)
        XCTAssertFalse(app.state == .runningForeground)
        app.activate()
        XCTAssertTrue(app.tabBars.buttons["Names"].isSelected)
    }
}

import XCTest

/// Inspect the keys exposed to an accessibility client. The keyboard itself is a system view.
final class KeyboardProbe: XCTestCase {
    @MainActor func testKeys() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Form"].tap()
        app.textFields["name"].tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        func show(_ node: XCUIElementSnapshot) {
            if node.elementType == .key || node.elementType == .button {
                print("value \(node.elementType == .key ? "key" : "button") id=\(node.identifier) label=\(node.label) value=\(node.value ?? "-")")
            }
            node.children.forEach(show)
        }
        show(try keyboard.snapshot())
        if keyboard.buttons["shift"].exists {
            keyboard.buttons["shift"].tap()
        } else if keyboard.keys["shift"].exists {
            keyboard.keys["shift"].tap()
        }
        print("value after shift")
        show(try keyboard.snapshot())
    }
}

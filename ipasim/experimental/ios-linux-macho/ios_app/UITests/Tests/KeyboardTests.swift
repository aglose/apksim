import XCTest

final class KeyboardTests: FixtureTests {
    @MainActor
    func testSoftwareKeysFollowFocus() {
        open("Form")
        let name = app.textFields["name"]
        let password = app.secureTextFields["Password"]
        let keyboard = app.keyboards.firstMatch
        let a = keyboard.keys["a"]
        XCTAssertFalse(a.exists)
        name.tap()
        XCTAssertTrue(a.waitForExistence(timeout: 5))
        XCTAssertTrue(a.isHittable)
        XCTAssertTrue(keyboard.frame.contains(a.frame))
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(keyboard.keys["space"].label, " ")
        keyboard.keys["space"].tap()
        keyboard.keys["z"].tap()
        XCTAssertEqual(name.value as? String, "a z")
        keyboard.keys["delete"].tap()
        keyboard.keys["b"].tap()
        XCTAssertEqual(name.value as? String, "a b")

        password.tap()
        a.tap()
        keyboard.keys["q"].tap()
        XCTAssertEqual(name.value as? String, "a b")
        keyboard.buttons["Return"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertFalse(a.exists)
        XCTAssertFalse(a.isHittable)
        XCTAssertEqual(password.value(forKey: "hasKeyboardFocus") as? Bool, false)
        app.buttons["Greet"].tap()
        XCTAssertEqual(app.staticTexts["greeting"].label, "Hello, a b! 2 secret letters")
    }

    @MainActor
    func testShiftAppliesToOneLetter() {
        open("Form")
        let name = app.textFields["name"]
        name.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.keys["a"].waitForExistence(timeout: 5))
        XCTAssertEqual(keyboard.keys["a"].identifier, "")
        XCTAssertFalse(keyboard.keys["A"].exists)
        keyboard.buttons["shift"].tap()
        XCTAssertTrue(keyboard.keys["A"].waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.keys["a"].exists)
        keyboard.keys["A"].tap()
        XCTAssertTrue(keyboard.keys["s"].waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.keys["S"].exists)
        keyboard.keys["s"].tap()
        XCTAssertEqual(name.value as? String, "As")
        XCTAssertEqual(name.value(forKey: "hasKeyboardFocus") as? Bool, true)
    }

    @MainActor
    func testTextViewReturnInsertsNewline() {
        app.buttons["More Controls"].tap()
        let letter = app.textViews["letter"]
        letter.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        keyboard.buttons["Return"].tap()
        XCTAssertTrue((letter.value as? String)?.contains("\n") == true)
        XCTAssertTrue(keyboard.exists)
        XCTAssertEqual(letter.value(forKey: "hasKeyboardFocus") as? Bool, true)
        keyboard.keys["delete"].tap()
        XCTAssertEqual(letter.value as? String, "Dear reader")
    }
}

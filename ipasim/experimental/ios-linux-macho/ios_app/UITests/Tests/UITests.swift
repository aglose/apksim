import CoreLocation
import XCTest

class FixtureTests: XCTestCase {
    var app: XCUIApplication!

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--reset"]
        app.launch()
    }

    @MainActor
    func open(_ tab: String) { app.tabBars.buttons[tab].tap() }
}

/// What has to pass.
final class PassingTests: FixtureTests {
    @MainActor
    func testTabs() {
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
        XCTAssertFalse(app.tabBars.buttons["Names"].isSelected)
        XCTAssertEqual(app.tabBars.buttons.count, 4)
        open("Names")
        XCTAssertTrue(app.navigationBars["Names"].exists)
        XCTAssertTrue(app.tabBars.buttons["Names"].isSelected)
        XCTAssertFalse(app.staticTexts["status"].exists, "The page of the first tab is gone")
        open("Home")
        XCTAssertEqual(app.staticTexts["status"].label, "Ready")
    }

    @MainActor
    func testPushAndBack() {
        XCTAssertFalse(app.navigationBars["Details"].exists)
        app.buttons["Show Details"].tap()
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["about"].label, "All about it")
        app.navigationBars["Details"].buttons["Mark"].tap()
        XCTAssertTrue(app.staticTexts["marked"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["about"].exists)
    }

    @MainActor
    func testTextField() {
        open("Form")
        let field = app.textFields["name"]
        XCTAssertEqual(field.placeholderValue, "Your name")
        XCTAssertEqual(field.value as? String, "Your name", "An empty field says its placeholder")
        XCTAssertEqual(app.keyboards.count, 0)
        // UNDOCUMENTED KVC key. The app can type on behalf of a field without having focus itself.
        let password = app.secureTextFields["Password"]
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, false)
        field.tap()
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true)
        XCTAssertEqual(password.value(forKey: "hasKeyboardFocus") as? Bool, false)
        XCTAssertEqual(app.value(forKey: "hasKeyboardFocus") as? Bool, false)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("ada")
        XCTAssertEqual(field.value as? String, "ada")
        field.typeText(XCUIKeyboardKey.delete.rawValue + "a l")
        password.tap()
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, false)
        XCTAssertEqual(password.value(forKey: "hasKeyboardFocus") as? Bool, true)
        app.secureTextFields["Password"].typeText("open\n")
        XCTAssertNotEqual(app.secureTextFields.firstMatch.value as? String, "open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(password.value(forKey: "hasKeyboardFocus") as? Bool, false)
        app.buttons["Greet"].tap()
        XCTAssertEqual(app.staticTexts["greeting"].label, "Hello, ada l! 4 secret letters")
    }

    @MainActor
    func testScrollingList() {
        open("Names")
        let table = app.tables["names"], far = app.staticTexts["Name 40"]
        XCTAssertTrue(table.cells.staticTexts["Name 0"].isHittable)
        var swipes = 0
        while !(far.exists && far.isHittable) && swipes < 12 {
            table.swipeUp()
            swipes += 1
        }
        XCTAssertGreaterThan(swipes, 0)
        far.tap()
        XCTAssertTrue(app.navigationBars["Chose 40"].waitForExistence(timeout: 5))
        for _ in 0..<12 where !app.staticTexts["Name 0"].exists { table.swipeDown() }
        XCTAssertTrue(app.staticTexts["Name 0"].exists)
    }

    @MainActor
    func testAlert() {
        app.buttons["Show Alert"].tap()
        let alert = app.alerts["Delete the item?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["This cannot be undone."].exists)
        XCTAssertEqual(alert.buttons.count, 2)
        XCTAssertFalse(app.buttons["Show Details"].isHittable)
        alert.buttons["Delete"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["status"].label, "Deleted")
    }

    @MainActor
    func testRelaunchWithArguments() {
        XCTAssertEqual(app.staticTexts["arguments"].label, "Arguments: --reset")
        XCTAssertEqual(app.staticTexts["mode"].label, "Mode: none")
        XCTAssertEqual(app.staticTexts["launches"].label, "Launch 1")
        app.terminate()
        XCTAssertEqual(app.state, .notRunning)
        app.launchArguments = ["--second", "--third"]
        app.launchEnvironment["FIXTURE_MODE"] = "a b=c"
        app.launch()
        XCTAssertEqual(app.staticTexts["arguments"].label, "Arguments: --second --third")
        XCTAssertEqual(app.staticTexts["mode"].label, "Mode: a b=c")
        XCTAssertEqual(app.staticTexts["launches"].label, "Launch 2")
        XCTAssertEqual(app.staticTexts["end"].label, "Not told of its end")
    }

    @MainActor
    func testStates() {
        XCTAssertEqual(app.state, .runningForeground)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertEqual(app.staticTexts["launches"].label, "Launch 1")
        app.launchArguments = []
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertEqual(app.staticTexts["launches"].label, "Launch 2")
    }

    @MainActor
    func testWaits() {
        let late = app.staticTexts["late"]
        XCTAssertFalse(late.waitForExistence(timeout: 1))
        app.buttons["Come Later"].tap()
        XCTAssertTrue(late.waitForExistence(timeout: 8))
        app.buttons["Go Later"].tap()
        XCTAssertTrue(late.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["status"].waitForNonExistence(timeout: 1))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Ready'"), object: app.staticTexts["status"])
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 5), .completed)
    }

    @MainActor
    func testControls() {
        let status = app.staticTexts["status"], power = app.switches["power"]
        XCTAssertFalse(app.buttons["Locked"].isEnabled)
        XCTAssertTrue(app.buttons["Show Alert"].isEnabled)
        XCTAssertEqual(power.label, "Power")
        XCTAssertEqual(power.value as? String, "0")
        power.tap()
        XCTAssertEqual(power.value as? String, "1")
        XCTAssertEqual(status.label, "Switched on")
        let sizes = app.segmentedControls.firstMatch
        XCTAssertTrue(sizes.buttons["Small"].isSelected)
        sizes.buttons["Large"].tap()
        XCTAssertTrue(sizes.buttons["Large"].isSelected)
        XCTAssertEqual(status.label, "Size Large")
        app.buttons["pad"].doubleTap()
        XCTAssertEqual(status.label, "Tapped twice")
        app.buttons["pad"].press(forDuration: 1)
        XCTAssertEqual(status.label, "Held")
    }

    @MainActor
    func testQueries() {
        XCTAssertEqual(app.buttons.matching(identifier: "Twin").count, 2)
        app.buttons.matching(identifier: "Twin").element(boundBy: 1).tap()
        XCTAssertEqual(app.staticTexts["status"].label, "Second twin")
        app.buttons["Twin"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["status"].label, "First twin")
        let begins = NSPredicate(format: "label BEGINSWITH %@", "Show ")
        XCTAssertEqual(app.buttons.matching(begins).count, 2)
        XCTAssertEqual(app.buttons.element(matching: NSPredicate(format: "label ENDSWITH 'Alert'")).label, "Show Alert")
        XCTAssertEqual(app.buttons.matching(begins).allElementsBoundByIndex.map(\.label), ["Show Details", "Show Alert"])
        XCTAssertEqual(app.descendants(matching: .switch).matching(identifier: "power").count, 1)
        XCTAssertEqual(app.staticTexts["status"].elementType, .staticText)
        XCTAssertEqual(app.staticTexts["status"].identifier, "status")
        XCTAssertFalse(app.buttons["No Such Button"].exists)
        XCTAssertFalse(app.buttons["No Such Button"].isHittable)
        XCTAssertEqual(app.scrollViews.containing(.staticText, identifier: "status").count, 1)
        XCTAssertEqual(app.scrollViews.containing(.staticText, identifier: "nothing").count, 0)
        open("Names")
        XCTAssertEqual(app.cells.containing(NSPredicate(format: "label == 'Name 3'")).count, 1)
        XCTAssertEqual(app.tables.children(matching: .cell).element(boundBy: 2).staticTexts.firstMatch.label, "Name 2")
        XCTAssertEqual(app.tables["names"].cells.element(boundBy: 0).staticTexts["Name 0"].exists, true)
    }

    @MainActor
    func testCoordinates() {
        let twin = app.buttons["Show Alert"], frame = twin.frame
        XCTAssertGreaterThan(frame.width, 20)
        let middle = twin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        XCTAssertEqual(middle.screenPoint.x, frame.midX, accuracy: 1)
        XCTAssertEqual(middle.screenPoint.y, frame.midY, accuracy: 1)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(app.staticTexts["status"].label, "Kept")
        open("Names")
        XCTAssertTrue(app.staticTexts["Name 0"].isHittable)
        app.staticTexts["Name 9"].press(forDuration: 0.05, thenDragTo: app.navigationBars["Names"])
        XCTAssertFalse(app.staticTexts["Name 0"].isHittable)
    }

    @MainActor
    func testOrientation() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let upright = app.windows.firstMatch.frame
        XCTAssertGreaterThan(upright.height, upright.width)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
    }

    @MainActor
    func testScreenshot() {
        let whole = XCUIScreen.main.screenshot(), part = app.buttons["Show Alert"].screenshot()
        XCTAssertGreaterThan(whole.image.size.height, part.image.size.height)
        XCTAssertEqual(Array(whole.pngRepresentation.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(part.image.size.width, app.buttons["Show Alert"].frame.width, accuracy: 1)
        let kept = XCTAttachment(screenshot: whole)
        kept.name = "home"
        kept.lifetime = .keepAlways
        add(kept)
    }

    @MainActor
    func testSwiftUI() {
        open("Swift")
        XCTAssertTrue(app.navigationBars["Swift Page"].exists)
        app.buttons["Add One"].tap()
        app.buttons["Add One"].tap()
        XCTAssertEqual(app.staticTexts["count"].label, "Count 2")
        XCTAssertEqual(app.switches["Bright"].value as? String, "0")
        app.switches["Bright"].switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["It is bright"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.switches["Bright"].value as? String, "1")
        let note = app.textFields["A note"]
        note.tap()
        note.typeText("tea\n")
        XCTAssertEqual(app.staticTexts["note"].label, "Note: tea")
        app.buttons["Further"].tap()
        XCTAssertTrue(app.staticTexts["The end of it"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Add One"].waitForExistence(timeout: 5))
    }

    /// Which type each kind of control has, and what it says.
    @MainActor
    func testKinds() {
        app.buttons["More Controls"].tap()
        XCTAssertTrue(app.navigationBars["Controls"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.buttons["BackButton"].label, "Home")
        XCTAssertEqual(app.sliders["volume"].value as? String, "50%")
        app.steppers["amount"].buttons["Increment"].tap()
        XCTAssertEqual(app.progressIndicators["progress"].value as? String, "25%")
        XCTAssertEqual(app.activityIndicators["busy"].label, "Progress halted")
        XCTAssertEqual(app.pageIndicators["pages"].value as? String, "page 1 of 3")
        XCTAssertEqual(app.textViews["letter"].value as? String, "Dear reader")
        XCTAssertEqual(app.searchFields["Find"].placeholderValue, "Find")
        XCTAssertTrue(app.images["star"].exists)
        XCTAssertTrue(app.otherElements["badge"].exists)
        XCTAssertEqual(app.links["Terms"].elementType, .link)
        XCTAssertEqual(app.otherElements["drawing"].label, "Drawing")
        XCTAssertFalse(app.staticTexts["Inside"].exists, "What is in one element is not there")
        let grid = app.collectionViews["grid"]
        XCTAssertEqual(grid.cells.element(boundBy: 1).label, "T1")
        XCTAssertFalse(grid.cells["T30"].exists, "A collection has only the cells it shows")
        app.sliders["volume"].adjust(toNormalizedSliderPosition: 0.9)
        XCTAssertGreaterThan(app.sliders["volume"].normalizedSliderPosition, 0.8)
        let text = app.textViews["letter"]
        XCTAssertEqual(text.value(forKey: "hasKeyboardFocus") as? Bool, false)
        text.tap()
        XCTAssertEqual(text.value(forKey: "hasKeyboardFocus") as? Bool, true)
    }

    /// What is presented is all there is.
    @MainActor
    func testPresented() {
        app.buttons["More Controls"].tap()
        app.buttons["Show Sheet"].tap()
        XCTAssertTrue(app.staticTexts["sheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Controls"].exists, "Behind the sheet")
        XCTAssertFalse(app.buttons["Show Choices"].isHittable)
        func bars(_ e: XCUIElementSnapshot) -> Int { e.children.reduce(e.elementType == .navigationBar ? 1 : 0) { $0 + bars($1) } }
        XCTAssertEqual(try bars(app.snapshot()), 0, "A snapshot has only what is in front")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["sheet"].waitForNonExistence(timeout: 5))
        app.buttons["Show Choices"].tap()
        let choices = app.sheets["What now?"]
        XCTAssertTrue(choices.waitForExistence(timeout: 5))
        XCTAssertEqual(choices.buttons.count, 3)
        choices.buttons["Move"].tap()
        XCTAssertTrue(app.buttons["Show Choices"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwiftControls() {
        app.buttons["More Controls"].tap()
        app.buttons["In SwiftUI"].tap()
        XCTAssertTrue(app.navigationBars["Swift Controls"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Controls"].exists)
        XCTAssertEqual(app.sliders["Level"].value as? String, "50%")
        app.steppers.buttons["Increment"].tap()
        XCTAssertEqual(app.steppers.firstMatch.label, "Amount 2")
        XCTAssertEqual(app.secureTextFields.firstMatch.placeholderValue, "Secret")
        XCTAssertTrue(app.buttons["Site"].exists)
        XCTAssertTrue(app.staticTexts["Starred"].exists)
        XCTAssertTrue(app.images["Loved"].exists)
        app.staticTexts["Tap me"].tap()
        XCTAssertTrue(app.staticTexts["Was tapped"].exists)
        XCTAssertTrue(app.staticTexts["Left, Right"].exists)
        app.buttons["Size, Small"].tap()
        app.buttons["Large"].tap()
        XCTAssertTrue(app.buttons["Size, Large"].waitForExistence(timeout: 5))
        let far = app.staticTexts["Row 30"]
        XCTAssertFalse(far.exists)
        for _ in 0..<10 where !far.exists { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(far.exists)
    }

    @MainActor
    func testGestures() {
        app.buttons["Show Details"].tap()
        let done = app.staticTexts["done"], canvas = app.otherElements["canvas"], wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertEqual(wheel.value as? String, "Choice 0")
        wheel.adjust(toPickerWheelValue: "Choice 4")
        XCTAssertEqual(done.label, "Picked 4")
        XCTAssertEqual(wheel.value as? String, "Choice 4")
        canvas.pinch(withScale: 2, velocity: 2)
        XCTAssertEqual(done.label, "Larger")
        canvas.pinch(withScale: 0.4, velocity: -1)
        XCTAssertEqual(done.label, "Smaller")
        canvas.rotate(1.2, withVelocity: 2)
        XCTAssertEqual(done.label, "Turned right")
        canvas.twoFingerTap()
        XCTAssertEqual(done.label, "Two fingers")
    }

    @MainActor
    func testAlertInTheWay() {
        var asked: [String] = []
        let monitor = addUIInterruptionMonitor(withDescription: "Deletion") { alert in
            asked.append(alert.label)
            alert.buttons["Delete"].tap()
            return true
        }
        app.buttons["Show Alert"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Twin"].firstMatch.tap()
        XCTAssertEqual(asked, ["Delete the item?"])
        XCTAssertEqual(app.staticTexts["status"].label, "First twin")
        removeUIInterruptionMonitor(monitor)
        app.buttons["Show Alert"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Show Details"].tap()
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 5), "Cancelled for the test")
    }

    @MainActor
    func testSeveralMatches() {
        let twin = app.buttons["Twin"]
        XCTAssertTrue(twin.exists)
        XCTAssertFalse(twin.isHittable)
        XCTAssertEqual(twin.staticTexts.count, 2)
        XCTAssertEqual(twin.firstMatch.staticTexts.count, 1)
        XCTAssertEqual(app.buttons["No Such Button"].staticTexts.count, 0)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "enabled == NO")).firstMatch.label, "Locked")
    }

    /// The list goes as far as a swipe makes it go, give or take a row or two.
    @MainActor
    func testSwipeDistance() {
        open("Names")
        let row = app.tables.cells.element(boundBy: 0)
        let start = row.frame.minY
        app.tables.firstMatch.swipeUp()
        XCTAssertEqual(start - row.frame.minY, 680, accuracy: 60)
        app.tables.firstMatch.swipeDown(velocity: .slow)
        XCTAssertEqual(start - row.frame.minY, 680 - 520, accuracy: 100)
    }

    @MainActor
    func testReturnKey() {
        open("Form")
        let field = app.textFields["name"]
        field.tap()
        field.typeText("eve")
        app.keyboards.buttons["Return"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "eve")
    }

    /// What is a yes or no is a no. What a query finds is a failure: FailingTests.
    @MainActor
    func testEndedApp() {
        app.terminate()
        let button = app.buttons["Show Alert"]
        XCTAssertFalse(button.exists)
        XCTAssertFalse(app.exists)
        XCTAssertFalse(button.isHittable)
        XCTAssertFalse(button.waitForExistence(timeout: 1))
        XCTAssertTrue(button.waitForNonExistence(timeout: 1))
        XCTAssertThrowsError(try app.snapshot())
        XCTAssertEqual(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.count, 0)
        XCUIDevice.shared.press(.home)
    }

    /// The device is there without the app, and stays as it is from one launch to the next.
    @MainActor
    func testDeviceBeforeLaunch() {
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in
            device.orientation = .portrait
            device.appearance = .light
        }
        func brightness() -> UInt8 {
            var pixel: [UInt8] = [0, 0, 0, 0]
            let one = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            one?.draw(app.screenshot().image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return pixel[1]
        }
        let light = brightness()
        app.terminate()
        device.orientation = .landscapeLeft
        device.appearance = .dark
        XCTAssertEqual(device.orientation, .landscapeLeft)
        XCTAssertEqual(device.appearance, .dark)
        for _ in 0..<2 {
            app.launch()
            XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
            XCTAssertLessThan(brightness(), light / 2)
            app.terminate()
            XCTAssertEqual(device.orientation, .landscapeLeft)
            XCTAssertEqual(device.appearance, .dark)
        }
    }

    /// Also when the app that is launched next never asks, and only the one after it does.
    @MainActor
    func testResetBeforeLaunch() {
        func launch(_ argument: String...) {
            app.launchArguments = ["--reset"] + argument
            app.launch()
        }
        app.terminate()
        app.resetAuthorizationStatus(for: .camera)
        launch("--ask-camera")
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Allow"].tap()
        XCTAssertTrue(app.staticTexts["Camera 3"].waitForExistence(timeout: 10))
        launch("--say-camera")
        XCTAssertEqual(app.staticTexts["status"].label, "Camera 3")
        app.terminate()
        app.resetAuthorizationStatus(for: .camera)
        launch()
        app.terminate()
        launch("--say-camera")
        XCTAssertEqual(app.staticTexts["status"].label, "Camera 0")
    }

    @MainActor
    func testActivities() {
        let label = XCTContext.runActivity(named: "Read the status") { _ in app.staticTexts["status"].label }
        XCTAssertEqual(label, "Ready")
    }
}

/// The system's question about notifications, once through a monitor and once as the system's own window. It is asked once in the life
/// of an installed app, so each class of these runs with the app installed anew, or on Linux with `--fresh`.
final class PermissionTests: FixtureTests {
    @MainActor
    func testMonitor() {
        var asked = ""
        let monitor = addUIInterruptionMonitor(withDescription: "Permission") { alert in
            asked = alert.label
            alert.buttons["Allow"].tap()
            return true
        }
        app.buttons["Ask Permission"].tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(system.alerts.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.alerts.count, 0, "It is not the app's")
        app.buttons["Twin"].firstMatch.tap()
        XCTAssertTrue(asked.contains("Send You Notifications"), asked)
        XCTAssertEqual(app.staticTexts["status"].label, "First twin")
        XCTAssertFalse(system.alerts.firstMatch.exists)
        removeUIInterruptionMonitor(monitor)
    }
}

/// What has to fail, each in its own way.
final class FailingTests: FixtureTests {
    @MainActor func testHittableInPredicate() { _ = app.buttons.matching(NSPredicate(format: "hittable == YES")).count }
    @MainActor func testWaitTimesOut() { XCTAssertTrue(app.staticTexts["late"].waitForExistence(timeout: 1)) }
    @MainActor func testTapOnNothing() { app.buttons["No Such Button"].tap() }
    @MainActor func testTwoMatches() { app.buttons["Twin"].tap() }
    @MainActor func testLabelOfNothing() { XCTAssertEqual(app.staticTexts["nothing"].label, "") }
    @MainActor func testWrongLabel() { XCTAssertEqual(app.staticTexts["status"].label, "Busy") }
    @MainActor func testIndexTooLarge() { app.buttons.matching(identifier: "Twin").element(boundBy: 2).tap() }
    @MainActor func testTypingWithoutFocus() { app.staticTexts["status"].typeText("x") }
    @MainActor func testQueryOfAnEndedApp() {
        app.terminate()
        app.buttons["Show Alert"].tap()
    }
    @MainActor func testCountInAnEndedApp() {
        app.terminate()
        XCTAssertEqual(app.buttons.count, 0)
    }
    @MainActor func testCountInsideInAnEndedApp() {
        app.terminate()
        XCTAssertEqual(app.buttons["Show Alert"].staticTexts.count, 0)
    }
    @MainActor func testAllInAnEndedApp() {
        app.terminate()
        XCTAssertTrue(app.buttons.allElementsBoundByIndex.isEmpty)
    }
    @MainActor func testBoundInAnEndedApp() {
        app.terminate()
        XCTAssertTrue(app.buttons.allElementsBoundByAccessibilityElement.isEmpty)
    }
    @MainActor func testWaitForStateTimesOut() { XCTAssertTrue(app.wait(for: .notRunning, timeout: 1)) }
    @MainActor func testMissingFromAlert() {
        app.buttons["Show Alert"].tap()
        app.alerts.buttons["Perhaps"].tap()
    }
}

/// Where a failure ends a test, and where the code goes on. "It went on" is never said.
final class StoppingTests: FixtureTests {
    /// The code in `body` goes on after its failure. The test ends once `wait` is over.
    @MainActor func fail(_ body: (XCTestExpectation) -> Void) {
        let ended = expectation(description: "The code after the failure")
        body(ended)
        wait(for: [ended], timeout: 5)
        XCTFail("It went on")
    }
    @MainActor func testMainActorTask() { fail { e in Task { @MainActor in XCTFail("In a task"); e.fulfill() } } }
    @MainActor func testDetachedTask() { fail { e in Task.detached { XCTFail("Elsewhere"); e.fulfill() } } }
    @MainActor func testMainQueue() { fail { e in DispatchQueue.main.async { XCTFail("In a block"); e.fulfill() } } }
    @MainActor func testTimer() { fail { e in Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in XCTFail("In a timer"); e.fulfill() } } }
    @MainActor func testQueryInTask() {
        fail { e in Task { @MainActor in _ = self.app.buttons["nothing"].label; e.fulfill() } }
    }
    @MainActor func testRunLoop() {
        Task { @MainActor in XCTFail("In a run loop") }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTFail("It went on")
    }
    /// Each block runs, those that were added last first, whatever the others did.
    @MainActor func testTeardownBlocks() {
        addTeardownBlock { XCTFail("The first block") }
        addTeardownBlock { @MainActor () async in
            XCTFail("The second block")
            await Task.yield()
        }
    }
    var status = ""
    @MainActor func testAsync() async {
        await Task.yield()
        _ = app.buttons["nothing"].label  // once: a second failure in here ends Apple's process of the tests
        status = app.staticTexts["status"].label
        addTeardownBlock { @MainActor in XCTAssertEqual(self.status, "Ready", "It did not go on") }
    }
    /// A query that fails ends the test, also one that goes on after failures.
    @MainActor func testQueryThoughItContinues() {
        continueAfterFailure = true
        XCTFail("A failure")
        XCTFail("Another")
        _ = app.buttons["nothing"].label
        XCTFail("It went on")
    }
}

final class BrokenSetUpTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCTFail("In setUp")
    }
    override func tearDown() { XCTFail("In tearDown") }
    func test() { XCTFail("It went on") }
}

/// Asks for what is not there, as it is told of a test.
final class AskingObserver: NSObject, XCTestObservation {
    func testCaseWillStart(_ test: XCTestCase) { ask(about: test, "testStart") }
    func testCaseDidFinish(_ test: XCTestCase) { ask(about: test, "testObservedEnd") }
    private func ask(about test: XCTestCase, _ name: String) {
        guard test.name.contains(name) else { return }
        MainActor.assumeIsolated { _ = XCUIApplication().staticTexts["nothing"].label }
        XCTAssertTrue(test.name.contains(name), "It goes on")
    }
}
/// The query ends the test before its setUp, and the next one runs.
final class ObservedTests: XCTestCase {
    private static let observer = AskingObserver()
    override class func setUp() { XCTestObservationCenter.shared.addTestObserver(observer) }
    override class func tearDown() { XCTestObservationCenter.shared.removeTestObserver(observer) }
    override func setUp() { XCTAssertFalse(name.contains("testStart"), "It went on") }
    func testStart() { XCTFail("It went on") }
    func testThen() {}
}

/// The process of the tests ends in the middle of one, by itself or by `--timeout`. Not for a Mac: Xcode 26.1 ends as well when a UI test crashes.
final class CrashingTests: FixtureTests {
    @MainActor func testCrash() { if !app.buttons["Not There"].exists { fatalError("The tests crash") } }
    @MainActor func testHang() { _ = app.staticTexts["late"].waitForExistence(timeout: 3600) }

    /// Told of the end of a test, an observer cannot fail it any more on Apple's: its process ends. Here that test fails, and the others run.
    private static let observer = AskingObserver()
    override class func setUp() { XCTestObservationCenter.shared.addTestObserver(observer) }
    override class func tearDown() { XCTestObservationCenter.shared.removeTestObserver(observer) }
    func testObservedEnd() {}
}

final class SkippedTests: XCTestCase {
    @MainActor func testSkipped() throws { throw XCTSkip("not today") }
}

/// Passes on Apple's simulator, and must fail by name where a part of XCUITest is missing.
final class UnsupportedTests: FixtureTests {
    @MainActor func testAppCrashes() {  // passes on Apple's simulator, where a crash that no assertion sees ends in a log
        app.buttons["Show Details"].tap()
        app.buttons["Crash"].tap()
        _ = app.wait(for: .notRunning, timeout: 10)
    }
    @MainActor func testPlace() {
        defer { XCUIDevice.shared.location = nil }
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 1, longitude: 2))
    }
}

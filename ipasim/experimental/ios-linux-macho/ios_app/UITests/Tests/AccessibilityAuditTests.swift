import XCTest

final class AccessibilityAuditTests: FixtureTests {
    @MainActor
    private func showCanvas() {
        app.buttons["Show Details"].tap()
        XCTAssertTrue(app.otherElements["canvas"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testIgnoreDescriptions() throws {
        showCanvas()
        var canvas: XCUIAccessibilityAuditIssue?
        try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
            XCTAssertEqual(issue.auditType, .sufficientElementDescription)
            XCTAssertFalse(issue.compactDescription.isEmpty)
            XCTAssertFalse(issue.detailedDescription.isEmpty)
            if issue.element?.identifier == "canvas" {
                XCTAssertNil(canvas)
                canvas = issue
            }
            return true
        }
        let element = try XCTUnwrap(canvas?.element)
        XCTAssertTrue(element.exists)
        XCTAssertEqual(element.elementType, .other)
        XCTAssertEqual(element.label, "")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Show Details"].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
            XCTAssertNotEqual(issue.element?.identifier, "canvas")
            XCTAssertNotEqual(issue.element?.identifier, "power")
            return true
        }
    }

    @MainActor
    func testHitRegions() throws {
        app.buttons["More Controls"].tap()
        XCTAssertTrue(app.links["Terms"].waitForExistence(timeout: 5))
        var smallDrawing = false
        try app.performAccessibilityAudit(for: .hitRegion) { issue in
            XCTAssertEqual(issue.auditType, .hitRegion)
            if issue.element?.identifier == "drawing" { smallDrawing = true }
            XCTAssertNotEqual(issue.element?.identifier, "badge")
            return true
        }
        XCTAssertTrue(smallDrawing, "The accessible drawing is 24 by 12 points, the same size as the silent badge")
        try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
            XCTAssertNotEqual(issue.element?.identifier, "badge", "The badge is not an accessibility element")
            XCTAssertNotEqual(issue.element?.identifier, "drawing", "The drawing has a label")
            return true
        }
    }

    @MainActor
    func testThrowingHandler() throws {
        enum Stop: Error { case found }
        showCanvas()
        var calls = 0
        do {
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) { _ in
                calls += 1
                throw Stop.found
            }
            XCTFail("The audit swallowed the handler error")
        } catch Stop.found {}
        XCTAssertEqual(calls, 1)
    }

    // Intentional failures. The handler chooses only the unlabeled canvas in the first case.
    @MainActor
    func testReportCanvas() throws {
        showCanvas()
        try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
            issue.element?.identifier != "canvas"
        }
    }

    @MainActor
    func testNoHandler() throws {
        showCanvas()
        try app.performAccessibilityAudit(for: .sufficientElementDescription)
    }

    // Ignoring all findings must not hide unsupported checks on Linux.
    @MainActor
    func testAll() throws {
        try app.performAccessibilityAudit { _ in true }
    }

    @MainActor
    func testMixedUnsupported() throws {
        continueAfterFailure = true
        // Even a caller that catches the error cannot turn an unsupported audit into a passing test.
        do { try app.performAccessibilityAudit(for: [.contrast, .sufficientElementDescription]) { _ in true } }
        catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }
}

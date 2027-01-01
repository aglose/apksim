// Look at imports of the object from this client. Keep parameters nonconstant.
import XCTest

func comparison(_ a: Int, _ b: Int, _ x: Double, _ y: Double) {
    XCTAssertEqual(a, b, accuracy: 2)
    XCTAssertNotEqual(a, b, accuracy: 2)
    XCTAssertNotEqual(x, y, accuracy: 0.01)
}

func wait(_ expectation: XCTestExpectation) async {
    _ = await XCTWaiter.fulfillment(of: [expectation], timeout: 2)
    _ = await XCTWaiter().fulfillment(of: [expectation], timeout: 2)
}

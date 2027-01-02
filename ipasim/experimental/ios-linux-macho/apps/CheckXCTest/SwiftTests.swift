import XCTest
import Dispatch

private enum SampleError: Error { case example }

final class SwiftTests: XCTestCase {
  func testAssertions() throws {
    let object = NSObject()
    XCTAssert(true)
    XCTAssertTrue(true)
    XCTAssertFalse(false)
    XCTAssertNil(nil)
    XCTAssertNotNil(object)
    XCTAssertIdentical(object, object)
    XCTAssertNotIdentical(object, NSObject())
    XCTAssertEqual("word", "word")
    XCTAssertEqual(2.1, 2.11, accuracy: 0.02)
    XCTAssertNotEqual(Int8(100), Int8(-100), accuracy: 1)
    XCTAssertNotEqual(Int64.min, Int64.max, accuracy: Int64.max)
    XCTAssertEqual(Int8(-60), Int8(60), accuracy: 120)
    XCTAssertEqual(Int.min, Int.min + 1, accuracy: 1)
    XCTAssertNotEqual(UInt64(0), UInt64.max, accuracy: 1)
    XCTAssertNotEqual(1, 2)
    XCTAssertGreaterThan(3, 2)
    XCTAssertGreaterThanOrEqual(2, 2)
    XCTAssertLessThan(1, 3)
    XCTAssertLessThanOrEqual(1, 1)
    func fail() throws { throw SampleError.example }
    XCTAssertThrowsError(try fail()) { XCTAssertTrue($0 is SampleError) }
    XCTAssertNoThrow(try XCTUnwrap(Int("7")))
    let number = try XCTUnwrap(Int("8"))
    XCTAssertEqual(number, 8)
    try XCTSkipUnless(true)
    let sent = expectation(description: "callback")
    DispatchQueue.main.async { sent.fulfill() }
    wait(for: [sent], timeout: 2)
  }
  func testSkip() throws { try XCTSkipIf(true, "Swift skip") }

  func testAsync() async {
    let sent = expectation(description: "async callback")
    DispatchQueue.main.async { sent.fulfill() }
    await fulfillment(of: [sent], timeout: 2)
  }
}

final class SwiftFailureTests: XCTestCase {
  func testFailure() {
    continueAfterFailure = true
    XCTAssertEqual(2, 3, "Swift mismatch")
    XCTAssertEqual(Int8(100), Int8(-100), accuracy: 1, "outside tolerance")
  }
  func testUnwrap() throws { _ = try XCTUnwrap(Int("bad")) }
  func testAsyncThrows() async throws { throw SampleError.example }
}

// A failure in an async function or a block of the main queue ends its test, not the process.
final class StoppingTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }
  func testTask() {
    let sent = expectation(description: "after the failure")
    Task { @MainActor in XCTFail("in a task"); sent.fulfill() }
    wait(for: [sent], timeout: 5)
    XCTFail("it went on")
  }
  func testTeardown() {
    addTeardownBlock { XCTFail("in a block") }
    addTeardownBlock { @MainActor () async in XCTFail("in an async block") }
  }
}

final class BrokenSetUpTests: XCTestCase {
  override func setUp() async throws { continueAfterFailure = false; XCTFail("in setUp") }
  override func tearDown() async throws { XCTFail("in tearDown"); await Task.yield(); XCTFail("to its end") }
  func test() { XCTFail("it went on") }
}

// Each ends the process, so it gets a run of its own.
final class EndingTests: XCTestCase {
  func testExit() { exit(0) }
  func testExitWhileReading() {
    read()
    exit(0)
  }
  func testKill() { kill(getpid(), SIGKILL) }
  // The end of a process writes out every stream, and waits for whoever is reading from one.
  func testCrashWhileReading() {
    read()
    fatalError("the tests crash")
  }
  private func read() {
    var ends: [Int32] = [0, 0]
    pipe(&ends)
    let nothing = fdopen(ends[0], "r")
    Thread.detachNewThread { _ = fgetc(nothing) }
    Thread.sleep(forTimeInterval: 0.2)
  }
}
final class EndingClassTests: XCTestCase {
  override class func setUp() { XCTFail("in the class") }
  func test() { exit(0) }
}

/// Observers of the tests that fail themselves. Observed: a failure at the start of a test is that test's, and it goes on.
final class ObservedTests: XCTestCase {
  final class Observer: NSObject, XCTestObservation {
    func testCaseWillStart(_ test: XCTestCase) {
      if test.name.contains("testStart") { XCTFail("at the start") }
    }
    func testCaseDidFinish(_ test: XCTestCase) {
      if test.name.contains("testFinish") { XCTFail("at the end") }
      if test.name.contains("testRaise") { NSException(name: .genericException, reason: "raised", userInfo: nil).raise() }
    }
  }
  static let observer = Observer()
  override class func setUp() { XCTestObservationCenter.shared.addTestObserver(observer) }
  override class func tearDown() { XCTestObservationCenter.shared.removeTestObserver(observer) }
  func testFinish() {}
  func testRaise() {}
  func testStart() { print("the body ran") }
  func testThen() {}
}

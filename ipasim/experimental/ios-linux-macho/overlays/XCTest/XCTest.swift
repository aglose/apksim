// The Clang module supplies test discovery, lifecycle, observation and synchronous waits.
@_exported import XCTest
@_exported import Foundation
import Dispatch

public func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
  ApxXCTFail(message.isEmpty ? "failed" : message, String(describing: file), Int(line))
}

// Evaluate each expression once and defer the user's diagnostic until it is needed.
private func check(_ name: String, _ message: () -> String, _ file: StaticString, _ line: UInt,
                   _ failure: () throws -> String?) {
  let reason: String
  do {
    guard let text = try failure() else { return }
    reason = text
  } catch { reason = "threw error \"\(error)\"" }
  let detail = message()
  XCTFail("\(name) failed: \(reason)" + (detail.isEmpty ? "" : " - " + detail), file: file, line: line)
}

public func XCTAssert(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssert", message, file, line) { try expression() ? nil : "expected true" }
}
public func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                          file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertTrue", message, file, line) { try expression() ? nil : "expected true" }
}
public func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                           file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertFalse", message, file, line) { try expression() ? "expected false" : nil }
}
public func XCTAssertNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertNil", message, file, line) { try expression().map { "expected nil, got \($0)" } }
}
public func XCTAssertNotNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertNotNil", message, file, line) { try expression() == nil ? "unexpected nil" : nil }
}

private func compare<T>(_ name: String, _ lhs: () throws -> T, _ rhs: () throws -> T, _ op: (T, T) -> Bool,
                        _ message: () -> String, _ file: StaticString, _ line: UInt) {
  check(name, message, file, line) {
    let a = try lhs(), b = try rhs()
    return op(a, b) ? nil : "\"\(String(describing: a))\" and \"\(String(describing: b))\""
  }
}

public func XCTAssertEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertEqual", lhs, rhs, ==, message, file, line)
}

public func XCTAssertNotEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertNotEqual", lhs, rhs, !=, message, file, line)
}

public func XCTAssertIdentical(_ lhs: @autoclosure () throws -> AnyObject?, _ rhs: @autoclosure () throws -> AnyObject?,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertIdentical", lhs, rhs, ===, message, file, line)
}

public func XCTAssertNotIdentical(_ lhs: @autoclosure () throws -> AnyObject?, _ rhs: @autoclosure () throws -> AnyObject?,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertNotIdentical", lhs, rhs, !==, message, file, line)
}

public func XCTAssertGreaterThan<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertGreaterThan", lhs, rhs, >, message, file, line)
}

public func XCTAssertGreaterThanOrEqual<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertGreaterThanOrEqual", lhs, rhs, >=, message, file, line)
}

public func XCTAssertLessThan<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertLessThan", lhs, rhs, <, message, file, line)
}

public func XCTAssertLessThanOrEqual<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  compare("XCTAssertLessThanOrEqual", lhs, rhs, <=, message, file, line)
}

public func XCTAssertEqual<T: FloatingPoint>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    accuracy: T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertEqual", message, file, line) {
    let a = try lhs(), b = try rhs()
    return a == b || abs(a - b) <= accuracy ? nil : "\(a) and \(b) differ by more than \(accuracy)"
  }
}
private func negative<I: BinaryInteger>(_ value: I) -> Bool { value < 0 }

private func distance<T: Numeric>(_ a: T, _ b: T) -> T.Magnitude {
  // Opposite signed extremes are a full unsigned range apart. Their difference need not fit in T.
  if let x = a as? any BinaryInteger, let y = b as? any BinaryInteger, negative(x) != negative(y) {
    return a.magnitude + b.magnitude
  }
  return (a.magnitude > b.magnitude ? a - b : b - a).magnitude
}
public func XCTAssertEqual<T: Numeric>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    accuracy: T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertEqual", message, file, line) {
    let a = try lhs(), b = try rhs()
    return a == b || distance(a, b) <= accuracy.magnitude ? nil : "\(a) and \(b) differ by more than \(accuracy)"
  }
}
public func XCTAssertNotEqual<T: FloatingPoint>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    accuracy: T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertNotEqual", message, file, line) {
    let a = try lhs(), b = try rhs()
    return a == b || abs(a - b) <= accuracy ? "\(a) and \(b) do not differ by more than \(accuracy)" : nil
  }
}
public func XCTAssertNotEqual<T: Numeric>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T,
    accuracy: T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertNotEqual", message, file, line) {
    let a = try lhs(), b = try rhs()
    return a == b || distance(a, b) <= accuracy.magnitude ? "\(a) and \(b) do not differ by more than \(accuracy)" : nil
  }
}
public func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line, _ errorHandler: (Error) -> Void = { _ in }) {
  check("XCTAssertThrowsError", message, file, line) {
    do { _ = try expression(); return "did not throw" }
    catch { errorHandler(error); return nil }
  }
}
public func XCTAssertNoThrow<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line) {
  check("XCTAssertNoThrow", message, file, line) { _ = try expression(); return nil }
}

// When this error reaches the Objective-C test invocation the assertion has already been recorded.
private struct UnwrapFailure: CustomNSError {
  static var errorDomain: String { "ApxXCTUnwrap" }
  var errorCode: Int { 1 }
  var errorUserInfo: [String: Any] { [:] }
}
public func XCTUnwrap<T>(_ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line) throws -> T {
  var result: T?
  check("XCTUnwrap", message, file, line) {
    result = try expression()
    return result == nil ? "expected a non-nil value of type \(T.self)" : nil
  }
  guard let value = result else { throw UnwrapFailure() }
  return value
}

public struct XCTSkip: CustomNSError {
  public let message: String?
  public init(_ message: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
    self.message = message
  }
  public static var errorDomain: String { "ApxXCTSkip" }
  public var errorCode: Int { 1 }
  public var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: message ?? "skipped"] }
}
public func XCTSkipIf(_ condition: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String? = nil,
                      file: StaticString = #filePath, line: UInt = #line) throws {
  if try condition() { throw XCTSkip(message(), file: file, line: line) }
}
public func XCTSkipUnless(_ condition: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String? = nil,
                          file: StaticString = #filePath, line: UInt = #line) throws {
  if try !condition() { throw XCTSkip(message(), file: file, line: line) }
}

// Between the two an async function runs, which no failure may end in its middle (Tests.m).
@_silgen_name("ApxXCTAwaits") private func awaits(_ begins: Bool)

extension XCTestCase {
  public func waitForExpectations(timeout: TimeInterval) {
    waitForExpectations(timeout: timeout, handler: nil)
  }
  public func fulfillment(of expectations: [XCTestExpectation], timeout: TimeInterval = .infinity,
                          enforceOrder: Bool = false) async {
    // Leave the calling actor free to deliver the fulfillment.
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().async {
        self.wait(for: expectations, timeout: timeout, enforceOrder: enforceOrder)
        continuation.resume()
      }
    }
  }
  public func addTeardownBlock(_ block: @escaping () throws -> Void) {
    __addTeardownBlock { do { try block() } catch { ApxXCTThrown(error) } }
  }
  public func addTeardownBlock(_ block: @escaping @Sendable () async throws -> Void) {
    __addTeardownBlock {
      awaits(true)
      defer { awaits(false) }
      let done = XCTestExpectation(description: "The teardown block")
      Task {
        do { try await block() } catch { ApxXCTThrown(error) }
        done.fulfill()
      }
      if XCTWaiter().wait(for: [done], timeout: 600) != .completed { XCTFail("A teardown block did not come to its end") }
    }
  }
}

extension XCTWaiter {
  public func fulfillment(of expectations: [XCTestExpectation], timeout: TimeInterval = .infinity,
                          enforceOrder: Bool = false) async -> XCTWaiter.Result {
    await withCheckedContinuation { (continuation: CheckedContinuation<XCTWaiter.Result, Never>) in
      DispatchQueue.global().async {
        continuation.resume(returning: self.wait(for: expectations, timeout: timeout, enforceOrder: enforceOrder))
      }
    }
  }
  public class func fulfillment(of expectations: [XCTestExpectation], timeout: TimeInterval = .infinity,
                                enforceOrder: Bool = false) async -> XCTWaiter.Result {
    await XCTWaiter().fulfillment(of: expectations, timeout: timeout, enforceOrder: enforceOrder)
  }
}

extension XCTContext {
  public class func runActivity<Result>(named name: String, block: (any XCTActivity) throws -> Result) rethrows -> Result {
    try run(name, block) { throw $0 }
  }
  private class func run<Result>(_ name: String, _ block: (any XCTActivity) throws -> Result, rescue: (any Error) throws -> Result) rethrows -> Result {
    var result: Result?, thrown: (any Error)?
    __runActivityNamed(name) { activity in
      do { result = try block(activity) } catch { thrown = error }
    }
    if let thrown { return try rescue(thrown) }
    return result!
  }
}

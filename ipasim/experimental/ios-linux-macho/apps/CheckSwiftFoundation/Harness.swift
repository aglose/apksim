import Foundation

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: @autoclosure () throws -> T, _ want: T, file: String = #fileID, line: Int = #line) {
  do {
    let got = try got()
    if got == want { passed += 1 } else { fail("got \(got), not \(want)", file, line) }
  } catch { fail("threw \(error), not \(want)", file, line) }
}
func expect(_ ok: @autoclosure () throws -> Bool, file: String = #fileID, line: Int = #line) { expect(try ok(), true, file: file, line: line) }
func expectNil<T>(_ got: T?, file: String = #fileID, line: Int = #line) { if let got { fail("got \(got), not nil", file, line) } else { passed += 1 } }
func fail(_ what: String, _ file: String = #fileID, _ line: Int = #line) {
  failed += 1
  print("FAIL \(file.split(separator: "/").last!):\(line): \(what)")
}
/// What it throws.
func thrown(_ body: () throws -> Void) -> any Error {
  do { try body() } catch { return error }
  return CancellationError()
}
let english = Locale(identifier: "en_US"), utc = TimeZone(identifier: "UTC")!
/// 24 December 2025, 09:41:05 UTC, a Wednesday.
let moment = Date(timeIntervalSince1970: 1_766_569_265)

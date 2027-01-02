// Protocols that types of the system's libraries conform to, by the use an app makes of them. What the documentation leaves open, such as the
// words of a description, is only asked to be there. tests/conformances.py compares the lists themselves.
import Foundation

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: @autoclosure () throws -> T, _ want: T, file: String = #fileID, line: Int = #line) {
  do {
    let got = try got()
    if got == want { passed += 1 } else { fail("got \(got), not \(want)", file, line) }
  } catch { fail("threw \(error), not \(want)", file, line) }
}
func expect(_ ok: @autoclosure () throws -> Bool, file: String = #fileID, line: Int = #line) { expect(try ok(), true, file: file, line: line) }
func fail(_ what: String, _ file: String = #fileID, _ line: Int = #line) { failed += 1; print("FAIL \(file.split(separator: "/").last!):\(line): \(what)") }
/// It comes back from JSON as it was.
func codes<T: Codable & Equatable>(_ v: T, file: String = #fileID, line: Int = #line) {
  expect(try JSONDecoder().decode([T].self, from: JSONEncoder().encode([v])), [v], file: file, line: line)
}
/// Equal ones hash alike, others are told apart.
func tells<T: Hashable>(_ a: T, _ b: T, file: String = #fileID, line: Int = #line) { expect(Set([a, b, a]).count, 2, file: file, line: line) }
func describes(_ v: Any, file: String = #fileID, line: Int = #line) {
  expect(v is any CustomStringConvertible || v is any CustomDebugStringConvertible, file: file, line: line)
  expect(!String(describing: v).isEmpty && !String(reflecting: v).isEmpty, file: file, line: line)
}
/// Refused by the compiler for what may not leave its task.
func sends<T: Sendable>(_ v: T) async -> T { await Task.detached { v }.value }

let parts: [(String, @MainActor () async throws -> Void)] = [
  ("SwiftUI", checkSwiftUI), ("Charts", checkCharts), ("Data", checkData), ("Kits", checkKits), ("Formats", checkFormats),
  ("Providers", checkProviders), ("Network", checkNetwork),
]
for (name, body) in parts {
  let before = passed + failed
  do { try await body() } catch { fail("\(name) threw \(error)") }
  print("\(name): \(passed + failed - before)")
}
print("DONE \(passed) passed, \(failed) failed")
exit(0)

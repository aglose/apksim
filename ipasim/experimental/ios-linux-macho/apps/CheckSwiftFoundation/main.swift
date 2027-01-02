import Foundation

let parts: [(String, () throws -> Void)] = [
  ("Values", checkValues), ("Bridging", checkBridging), ("Errors", checkErrors), ("Coding", checkCoding), ("Calendars", checkCalendars), ("Formats", checkFormats),
  ("Attributed", checkAttributed), ("Strings", checkStrings), ("Files", checkFiles),
]
for (name, body) in parts {
  let before = passed + failed
  do { try body() } catch { fail("\(name) threw \(error)") }
  print("\(name): \(passed + failed - before)")
}
await checkAsync()
print("DONE \(passed) passed, \(failed) failed")
exit(0)

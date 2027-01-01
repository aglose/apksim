// What a rotor steps through, in both directions, from an app's own kinds of content.
import Foundation
import SwiftUI

private struct Person: Identifiable { let id: Int, name: String, isIn: Bool }
/// Compiled as an app's: it has no idea of what the library asks it for.
private struct People: AccessibilityRotorContent {
  let all: [Person]
  var body: some AccessibilityRotorContent { ForEach(all) { p in if p.isIn { AccessibilityRotorEntry(p.name, id: p.id) } } }
}
private func way(_ r: _ApxTestRotor, _ forward: Bool) -> [String] { var all: [String] = []; while let s = r.step(forward) { all.append(s) }; return all }

private func rotors() {
  let people = [Person(id: 1, name: "Ann", isIn: true), Person(id: 2, name: "Bob", isIn: false), Person(id: 3, name: "Cy", isIn: true)], text = "a b", isLate = true
  var prepared = 0
  func content(_ gone: Set<AnyHashable> = []) -> _ApxTestRotor {
    _ApxTestRotor(gone: gone) {
      AccessibilityRotorEntry("First", id: "f") { prepared += 1 }
      People(all: people)
      if isLate { AccessibilityRotorEntry("Late", id: "l") } else { AccessibilityRotorEntry("Early", id: 0) }
      Group { AccessibilityRotorEntry(textRange: text.startIndex ..< text.endIndex); AccessibilityRotorEntry("Word", textRange: text.startIndex ..< text.endIndex) }
    }
  }
  let r = content()
  expect(way(r, true), ["First", "Ann", "Cy", "Late", "-", "Word"])
  expect(way(r, false), ["-", "Late", "Cy", "Ann", "First"], "back from the last one")
  expect(prepared, 2, "before each time that an entry is looked for")
  expect(way(content(), false).first, "Word", "without a place, backwards begins at the end")
  expect(way(content(["f", 3]), true), ["Ann", "Late", "-", "Word"], "what is not there is passed over")
  expect(_ApxTestRotor { ForEach(0 ..< 2) { AccessibilityRotorEntry(Text("n \($0)"), id: $0) } }.step(true), "n 0")
}
let rotorTests: [(String, () -> Void)] = [("rotors", rotors)]

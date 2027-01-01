// What is not done again though nothing asked for it: the counts of `_apxCounts`, never a time.
import Foundation
import SwiftUI

private func word(_ s: String) -> Text { Text(verbatim: s) }
private struct Notes: PreferenceKey { static var defaultValue: [String] { [] }; static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() } }

/// A page with many views, one of which writes what something around all of them reads.
private struct Busy: View {
  @State var ticks = 0
  @State var late = false
  var body: some View {
    VStack(spacing: 0) {
      Button { ticks += 1 } label: { word("t\(ticks)") }
      Button { late.toggle() } label: { word("late") }
      word("title").preference(key: Notes.self, value: ["title"])
      ForEach(0 ..< 50, id: \.self) { i in HStack(spacing: 0) { word("a"); word("b").padding(0) }.background(word("")) }
      Late(is: late)
    }
    .onPreferenceChange(Notes.self) { log.append($0.joined(separator: " ")) }
  }
}
private struct Late: View {
  let `is`: Bool
  var body: some View {
    VStack(spacing: 0) {
      if `is` {
        word("x").background(word("").preference(key: Notes.self, value: ["behind"])).overlay(word("").preference(key: Notes.self, value: ["over"]))
        ViewThatFits { word("y").background(word("").preference(key: Notes.self, value: ["fits"])) }
        Listed { word("z").background(word("").preference(key: Notes.self, value: ["listed"])) }
      }
    }
  }
}
/// Shows its content in places of its own.
private struct Listed<C: View>: View {
  @ViewBuilder var content: C
  var body: some View { Group(subviews: content) { all in ForEach(all) { $0 } } }
}
func countedPreferences() {
  _ = said()
  let w = _ApxTestWindow(Busy()); expect(said(), ["title"])
  func counted(_ s: String) -> [Int] { let was = _apxCounts; w.tap(s); return zip(_apxCounts, was).map(-) }
  _ = counted("t0")
  let c = counted("t1")
  expect(c[0] < 5, true, "\(c[0]) bodies"); expect(c[4] < 15, true, "\(c[4]) of the hundreds of nodes were asked again for a value that they do not have")
  expect(said(), [])
  w.tap("late"); expect(said(), ["title behind over fits listed"], "each of those that came is heard, and once")
  w.tap("late"); expect(said(), ["title"])
  w.tap("late"); expect(said(), ["title behind over fits listed"])
}

/// Backgrounds of backgrounds: every one is asked once.
func nestedLayers() {
  _ = said()
  struct Deep: View {
    let n: Int
    var body: some View { if n == 0 { word("x").preference(key: Notes.self, value: ["x"]) } else { AnyView(word("").background(Deep(n: n - 1))) } }
  }
  let was = _apxCounts[4], w = _ApxTestWindow(Deep(n: 12).onPreferenceChange(Notes.self) { log.append($0.joined(separator: " ")) })
  expect(said(), ["x"]); expect(_apxCounts[4] - was < 400, true, "\(_apxCounts[4] - was) questions for 12 layers")
  w.close()
}
let countTests: [(String, () -> Void)] = [("counted preferences", countedPreferences), ("nested layers", nestedLayers)]

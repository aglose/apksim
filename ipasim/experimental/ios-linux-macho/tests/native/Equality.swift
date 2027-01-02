// What counts as the same value. An app's `==` often leaves something out (all but an `id`): it decides nothing but what is documented to ask it.
import Foundation
import SwiftUI

private struct Todo: Identifiable, Equatable, Hashable {
  let id: Int
  var name: String, done = false
  static func == (a: Todo, b: Todo) -> Bool { a.id == b.id }
  func hash(into h: inout Hasher) { h.combine(id) }
}
private func said(_ t: Todo) -> String { "\(t.name)\(t.done ? "+" : "-")" }
nonisolated(unsafe) private var runs: [String: Int] = [:]
private func ran(_ s: String) { runs[s, default: 0] += 1 }

private struct Shows: View { let todo: Todo; var body: some View { Text(verbatim: "shows " + said(todo)) } }
private struct ShowsOrNot: View, Equatable {
  let todo: Todo, name: String
  static func == (a: Self, b: Self) -> Bool { a.todo == b.todo }
  var body: some View { Text(verbatim: name + said(todo)) }
}
private struct Given: ViewModifier { let todo: Todo; func body(content: Content) -> some View { VStack(spacing: 0) { content; Text(verbatim: "given " + said(todo)) } } }
private struct Best: EnvironmentKey { static let defaultValue = Todo(id: 0, name: "none") }
extension EnvironmentValues { fileprivate var best: Todo { get { self[Best.self] } set { self[Best.self] = newValue } } }
private struct ReadsBest: View { @Environment(\.best) var best; var body: some View { Text(verbatim: "best " + said(best)) } }
private struct First: PreferenceKey { static let defaultValue: Todo? = nil; static func reduce(value: inout Todo?, nextValue: () -> Todo?) { value = value ?? nextValue() } }
private struct Edits: View { @Binding var todo: Todo; var body: some View { Button("bound") { todo.done.toggle() } } }

private struct Todos: View {
  @State var one = Todo(id: 1, name: "a")
  @State var all = [Todo(id: 1, name: "x"), Todo(id: 2, name: "y")]
  @State var maybe: Todo? = Todo(id: 3, name: "m")
  @State var by = [Todo(id: 4, name: "k"): Todo(id: 5, name: "v")]
  var body: some View {
    VStack(spacing: 0) {
      Button("one") { one.done.toggle() }
      Button("all") { all[1].name += "!" }
      Button("maybe") { maybe?.done.toggle() }
      Button("by") { by[Todo(id: 4, name: "")]?.done.toggle() }
      Edits(todo: $one)
      Text(verbatim: "own " + said(one) + all.map(said).joined() + said(maybe!) + said(by.values.first!))
      Shows(todo: one)
      ShowsOrNot(todo: one, name: "asked by nobody ")
      ShowsOrNot(todo: one, name: "asked ").equatable()
      Text(verbatim: "c").modifier(Given(todo: one))
      ReadsBest().environment(\.best, one)
      Text(verbatim: "p").preference(key: First.self, value: one).overlayPreferenceValue(First.self) { t in Text(verbatim: "over " + (t.map(said) ?? "none")) }
    }
  }
}
/// Nothing that is written gets lost, and all that shows it is made again. Only `equatable()` lets the app's `==` say that there is nothing new.
func writes() {
  let w = _ApxTestWindow(Todos())
  func shows(_ s: String) -> [String] { ["shows " + s, "asked by nobody " + s, "asked a-", "c", "given " + s, "best " + s, "p", "over " + s] }
  expect(Array(w.texts.dropFirst(5)), ["own a-x-y-m-v-"] + shows("a-"))
  w.tap("one"); expect(Array(w.texts.dropFirst(5)), ["own a+x-y-m-v-"] + shows("a+"), "a member that == leaves out")
  w.tap("all"); w.tap("maybe"); w.tap("by"); expect(w.texts[5], "own a+x-y!-m+v+")
  w.tap("bound"); expect(Array(w.texts.dropFirst(5)), ["own a-x-y!-m+v+"] + shows("a-"), "through a binding")
}

private final class Person: Equatable { let id: Int, name: String; init(_ i: Int, _ n: String) { id = i; name = n }; static func == (a: Person, b: Person) -> Bool { a.id == b.id } }
private struct People: View {
  @State var who = Person(1, "Ann")
  var body: some View { VStack(spacing: 0) { Button("other") { who = Person(1, "Bea") }; Text(verbatim: who.name) } }
}
/// Another object is another value.
func objects() { let w = _ApxTestWindow(People()); w.tap("other"); expect(w.texts, ["other", "Bea"]) }

private enum Load: Equatable { case none, some([String]), failed(code: Int, String), done(Todo) }
private struct Values: View {
  @State var n = 0
  struct Row: View {
    let load: Load, list: [String], by: [String: [Int]], set: Set<String>, maybe: String?, any: Any, id: AnyHashable, range: Range<Int>, date: Date
    var body: some View { ran("row"); return Text(verbatim: "row") }
  }
  /// The same each time, and each time in memory of its own.
  func long(_ s: String) -> String { String(repeating: s, count: 20 + n * 0) }
  var load: Load { n < 4 ? .some([long("a")]) : n == 4 ? .failed(code: 4, long("f")) : n == 5 ? .failed(code: 5, long("f")) : .done(Todo(id: 1, name: "n\(n)")) }
  var body: some View {
    VStack(spacing: 0) {
      Button("again") { n += 1 }
      Row(load: load, list: [long("b"), long("c")], by: [long("d"): [1, 2]], set: [long("e"), "f"], maybe: long("g"), any: [long("h")], id: long("i"), range: 0 ..< 5, date: Date(timeIntervalSince1970: 5))
    }
  }
}
/// Equal values are known for such where nothing of the app's stands between: their views do not run again.
func equalValues() {
  runs = [:]
  let w = _ApxTestWindow(Values())
  for _ in 0 ..< 3 { w.tap("again") }
  expect(runs, ["row": 1], "nothing changed")
  w.tap("again"); expect(runs, ["row": 2], "another case"); w.tap("again"); expect(runs, ["row": 3], "another payload")
  w.tap("again"); w.tap("again"); expect(runs, ["row": 5], "what == of the payload does not see")
}

private struct Many: View {
  @State var rows = (0 ..< 1000).map { Todo(id: $0, name: "r\($0)") }
  struct Row: View { let todo: Todo; var body: some View { ran("row"); return Text(verbatim: said(todo)) } }
  var body: some View { VStack(spacing: 0) { Button("one") { rows[500].done.toggle() }; ForEach(rows) { Row(todo: $0) } } }
}
/// Of a thousand rows one runs again, with no help from the app.
func manyRows() {
  runs = [:]
  let w = _ApxTestWindow(Many()); expect(runs, ["row": 1000])
  w.tap("one"); expect(runs, ["row": 1001]); expect(w.texts[501], "r500+")
}
let equalityTests: [(String, () -> Void)] = [("writes", writes), ("objects", objects), ("equal values", equalValues), ("many rows", manyRows)]

// The kernel of SwiftUI, natively: compiled as an app is, against the module without our requirements, and run on a screen of letters
// (swift/SwiftUI/Core/PlatformTest.swift). Every test is a function; what is expected was worked out by hand.
import Combine
import Foundation
import Observation
import SwiftUI

nonisolated(unsafe) var log: [String] = [], failures = 0
func said() -> [String] { defer { log = [] }; return log }
func expect<T: Equatable>(_ is: T, _ should: T, _ what: String = "", line: Int = #line) {
  if `is` != should { failures += 1; print("  line \(line)\(what.isEmpty ? "" : ", \(what)"): \(`is`)\n    instead of \(should)") }
}

// MARK: State

struct Row: View {
  let name: String
  @State private var taps = 0
  @Environment(\.accent) private var accent
  var body: some View { Button(action: { taps += 1 }) { Text(verbatim: "\(name)\(taps)\(accent)") } }
}
enum AccentKey: EnvironmentKey { static var defaultValue: String { "-" } }
extension EnvironmentValues { var accent: String { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }

struct Rows: View {
  @State var names = ["a", "b", "c"]
  @State var n = 0
  var body: some View {
    VStack(spacing: 0) {
      Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
      Button(action: { names.reverse(); names.removeAll { $0 == "b" } }) { Text(verbatim: "shuffle") }
      if n % 2 == 0 { Row(name: "even") } else { Row(name: "odd") }
      ForEach(names, id: \.self) { Row(name: $0) }
    }
    .environment(\.accent, n > 1 ? "red" : "blue")
  }
}
func stateAndIdentity() {
  let w = _ApxTestWindow(Rows())
  expect(w.texts, ["n0", "shuffle", "even0blue", "a0blue", "b0blue", "c0blue"])
  w.tap("a0blue"); w.tap("even0blue"); w.tap("c0blue"); w.tap("c1blue")
  expect(measured, 1, "texts measured for one row"); expect(synced, 0, "lists of views changed for one row")
  expect(w.texts, ["n0", "shuffle", "even1blue", "a1blue", "b0blue", "c2blue"])
  w.tap("n0"); expect(w.texts[2], "odd0blue", "the other branch is another view")
  expect(measured, 2, "texts measured: the count and the row of the branch")
  w.tap("n1"); expect(w.texts, ["n2", "shuffle", "even0red", "a1red", "b0red", "c2red"])
  w.tap("shuffle"); expect(w.texts, ["n2", "shuffle", "even0red", "c2red", "a1red"], "rows keep their state by id")
}

struct Pair: Equatable { var left = 1, right = 2 }
struct Editor: View {
  @Binding var v: Int
  var body: some View { Button(action: { v += 1 }) { Text(verbatim: "+\(v)") } }
}
struct Bindings: View {
  @State var pair = Pair()
  @State var list = [10, 20]
  @State var maybe: Int?
  var body: some View {
    VStack(spacing: 0) {
      Editor(v: $pair.left); Editor(v: $pair.right); Editor(v: .constant(7))
      ForEach($list, id: \.self) { $x in Text(verbatim: "x\(x)") }
      Editor(v: $list[1])
      if let b = Binding($maybe) { Editor(v: b) } else { Button(action: { maybe = 5 }) { Text(verbatim: "none") } }
      Editor(v: Binding(get: { pair.left * 100 }, set: { pair.left = $0 / 100 + 1 }))
    }
  }
}
func bindings() {
  let w = _ApxTestWindow(Bindings())
  expect(w.texts, ["+1", "+2", "+7", "x10", "x20", "+20", "none", "+100"])
  w.tap("+1"); w.tap("+7"); w.tap("+20"); w.tap("none")
  expect(w.texts, ["+2", "+2", "+7", "x10", "x21", "+21", "+5", "+200"])
  w.tap("+5"); w.tap("+200")
  expect(w.texts, ["+3", "+2", "+7", "x10", "x21", "+21", "+6", "+300"], "a binding by closures writes through the state")
}

/// Properties inside properties, and one whose first value costs something.
@propertyWrapper struct Counter: DynamicProperty {
  @State private var n = 0
  @Environment(\.accent) private var accent
  var updates = 0
  mutating func update() { updates += 1 }
  var wrappedValue: String { get { "\(n)\(accent)\(updates)" } nonmutating set { n += 1 } }
}
nonisolated(unsafe) var made = 0
func costly() -> Int { made += 1; return made }
struct Nested: View {
  @Counter var c
  @LazyState var lazy = costly()
  @State var other = 0
  var body: some View {
    VStack(spacing: 0) {
      Button(action: { c = "" }) { Text(verbatim: c) }
      Button(action: { lazy += 10 }) { Text(verbatim: "lazy\(lazy)") }
      Button(action: { other += 1 }) { Text(verbatim: "other\(other)") }
    }
  }
}
struct Around: View { @State var n = 0; var body: some View { VStack(spacing: 0) { Nested(); Button(action: { n += 1 }) { Text(verbatim: "around\(n)") } } } }
func nestedProperties() {
  made = 0
  let w = _ApxTestWindow(Around())
  expect(w.texts, ["0-1", "lazy1", "other0", "around0"])
  w.tap("0-1"); w.tap("lazy1"); w.tap("around0"); w.tap("other0")
  expect(w.texts, ["1-1", "lazy11", "other1", "around1"]); expect(made, 1, "the first value of a LazyState is made once")
  // Apps copy and free it field by field, with offsets that they read from the library: one field less, and they take word 0 for an object.
  expect(Mirror(reflecting: LazyState(wrappedValue: 1)).children.map { "\(type(of: $0.value))" }, ["Storage", "Optional<_ApxLocation<Int>>"])
}

// MARK: Objects

final class Model: ObservableObject {
  @Published var n = 0
  var other = Pair()
  init() { log.append("model") }
}
@Observable final class Newer { var seen = 0; var unseen = 0 }
struct Child: View {
  @ObservedObject var m: Model
  @EnvironmentObject var e: Model
  var body: some View { let _ = log.append("child"); Text(verbatim: "m\(m.n)e\(e.n)"); Editor(v: $m.n) }
}
struct Objects: View {
  @StateObject var m = Model()
  @State var n = 0
  let e: Model
  var body: some View {
    VStack(spacing: 0) {
      Child(m: m).environmentObject(e)
      Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
      Editor(v: $m.other.left)
    }
  }
}
func observableObjects() {
  let e = Model(); log = []
  let w = _ApxTestWindow(Objects(e: e))
  expect(w.texts, ["m0e0", "+0", "n0", "+1"]); expect(said(), ["model", "child"])
  w.tap("+0"); expect(w.texts, ["m1e0", "+1", "n0", "+1"]); expect(said(), ["child"], "once for one change")
  w.tap("n0"); expect(said(), [], "the child has the same object and is skipped; no second model is made")
  e.n = 5; w.turn(); expect(w.texts[0], "m1e5"); expect(said(), ["child"])
  w.set(Objects(e: e)); expect(said(), [])
}
struct Seen: View {
  var m: Newer
  @Environment(Newer.self) var env
  var body: some View { let _ = log.append("body"); Text(verbatim: "\(m.seen)\(env.seen)"); Editor(v: Bindable(m).seen) }
}
func observation() {
  let a = Newer(), b = Newer()
  let w = _ApxTestWindow(VStack(spacing: 0) { Seen(m: a).environment(b) })
  expect(w.texts, ["00", "+0"]); _ = said()
  a.unseen += 1; w.turn(); expect(said(), [], "a property that the body did not read")
  a.seen += 1; a.seen += 1; w.turn(); expect(w.texts, ["20", "+2"]); expect(said(), ["body"])
  b.seen = 7; w.turn(); expect(w.texts, ["27", "+2"]); _ = said()
  w.tap("+2"); expect(w.texts, ["37", "+3"]); expect(said(), ["body"])
}

/// What a closure of the app reads that runs after the body: rows, labels of a style.
@Observable final class Item: Identifiable { let id: Int; var title: String; init(_ i: Int, _ t: String) { id = i; title = t } }
@Observable final class Shelf { var items = [Item(0, "milk"), Item(1, "eggs")]; var only = "" ; var shown: [Item] { items.filter { only.isEmpty || $0.title.contains(only) } } }
struct Named: ButtonStyle { let item: Item; func makeBody(configuration: Configuration) -> some View { VStack(spacing: 0) { configuration.label; Text(verbatim: "for \(item.title)") } } }
struct Counted: DynamicProperty { let item: Item; var length = 0; mutating func update() { length = item.title.count } }
struct Renames: View { @Bindable var item: Item; var body: some View { Text(verbatim: "renames \($item.title.wrappedValue)") } }
struct Shelves: View {
  let shelf: Shelf
  @State private var items: [Item]
  var length: Counted
  init(_ s: Shelf) { shelf = s; items = s.items; length = Counted(item: s.items[0]) }
  var body: some View {
    let _ = log.append("body")
    VStack(spacing: 0) {
      ForEach(items) { item in Text(verbatim: item.title) }
      ForEach(items.indices, id: \.self) { i in Editor(v: .constant(i)); Text(verbatim: "\(i)\(items[i].title)") }
      ForEach(shelf.shown) { Text(verbatim: "shown \($0.title)") }
      Button("b") {}.buttonStyle(Named(item: items[1]))
      Renames(item: items[1])
    }
  }
}
struct Length: View { var length: Counted; var body: some View { Text(verbatim: "length \(length.length)") } }
func observationInClosures() {
  let s = Shelf()
  let w = _ApxTestWindow(Shelves(s)); _ = said()
  expect(w.texts, ["milk", "eggs", "+0", "0milk", "+1", "1eggs", "shown milk", "shown eggs", "b", "for eggs", "renames eggs"])
  s.items[0].title = "bread"; w.turn()
  expect(w.texts, ["bread", "eggs", "+0", "0bread", "+1", "1eggs", "shown bread", "shown eggs", "b", "for eggs", "renames eggs"])
  s.items[1].title = "rice"; w.turn()
  expect(w.texts, ["bread", "rice", "+0", "0bread", "+1", "1rice", "shown bread", "shown rice", "b", "for rice", "renames rice"])
  _ = said(); s.items[1].title = "ricE"; w.turn(); expect(said(), [], "a row makes the rows run again, not the body")
  s.only = "b"; w.turn(); expect(Array(w.texts[6...]), ["shown bread", "b", "for ricE", "renames ricE"])
  let l = _ApxTestWindow(Length(length: Counted(item: s.items[0]))); expect(l.texts, ["length 5"])
  s.items[0].title = "tea"; l.turn(); expect(l.texts, ["length 3"], "what a property of the app's own reads in update()")
}
@Observable final class Slow { var list = Array(repeating: 0, count: 600); var still = 1; init() {} }
/// A thread is told before it writes: a body that runs in between must not be the last one.
func observationFromThreads() {
  struct V: View { let m: Slow; var body: some View { Text(verbatim: "list \(m.list.count)") } }
  let m = Slow(), w = _ApxTestWindow(V(m: m)), group = DispatchGroup()
  DispatchQueue.global().async(group: group) { func slow(_ l: inout [Int]) { Thread.sleep(forTimeInterval: 0.1); l.append(1) }; slow(&m.list) }
  while group.wait(timeout: .now()) != .success { w.turn(); usleep(1000) }
  w.turn(); expect(w.texts, ["list 601"])
  DispatchQueue.global().async(group: group) { for _ in 0 ..< 3000 { m.list.append(1) } }
  while group.wait(timeout: .now()) != .success { w.turn() }
  w.turn(); expect(w.texts, ["list 3601"], "the last of many")
}
/// A body that runs again and again must not leave more and more behind with the objects that it reads and that do not change.
func observationMemory() {
  struct V: View { let m: Slow; @State var n = 0; let got: (Binding<Int>) -> Void; var body: some View { let _ = got($n); Text(verbatim: "\(n % 2)\(m.still)\(m.list.isEmpty)") } }
  func resident() -> Int { let f = try! String(contentsOfFile: "/proc/self/statm", encoding: .utf8); return Int(f.split(separator: " ")[1])! * 4 }
  nonisolated(unsafe) var b: Binding<Int>!
  let m = Slow(), w = _ApxTestWindow(V(m: m) { b = $0 })
  func run(_ n: Int) { for _ in 0 ..< n { b.wrappedValue += 1; w.turn() } }
  run(2000); let before = resident()
  run(20000); let more = resident() - before
  expect(more < 3000, true, "kB more after 20000 bodies: \(more)")
}

// MARK: Actions

struct Lives: View {
  let name: String
  var body: some View { Text(verbatim: name).onAppear { log.append("+\(name)") }.onDisappear { log.append("-\(name)") } }
}
struct Actions: View {
  @State var n = 0
  @State var m = 0
  var body: some View {
    VStack(spacing: 0) {
      Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
      if n % 2 == 0 { VStack(spacing: 0) { Lives(name: "a"); Lives(name: "b") }.onAppear { log.append("+all") }.onDisappear { log.append("-all") } }
      Text(verbatim: "m\(m)")
      Text(verbatim: "id").id(n / 2).onAppear { log.append("never again") }
      Lives(name: "id\(n / 2)").id(n / 2)
    }
    .onChange(of: n) { old, new in log.append("\(old)>\(new)"); m = new * 10 }
    .onChange(of: m, initial: true) { log.append("m\(m)") }
  }
}
struct OldChange: View { @State var n = 0; var body: some View { Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }.onChange(of: n, perform: { log.append("new\($0)") }) } }
struct Never10: View { @State var n = 0; var body: some View { Text(verbatim: "n\(n)").onChange(of: n, initial: true) { n += 1 } } }
struct Wide { var a: String, b: String, n: Int }
func actions() {
  _ = said()
  let one: Any = Wide(a: "a", b: "b", n: 1), other: Any = Wide(a: "a", b: "b", n: 1), more: Any = Wide(a: "a", b: "b", n: 2)
  expect(_apxSame(one, other), true, "what Any holds, not where"); expect(_apxSame(one, more), false); expect(_apxSame(one, 1 as Any), false)
  let w = _ApxTestWindow(Actions())
  expect(said(), ["+a", "+b", "+all", "never again", "+id0", "m0"])
  w.tap("n0"); expect(said(), ["-all", "-a", "-b", "0>1", "m10"]); expect(w.texts, ["n1", "m10", "id", "id0"])
  w.tap("n1"); expect(said(), ["-id0", "+a", "+b", "+all", "+id1", "1>2", "m20"])
  w.host.end(); expect(said(), ["-all", "-a", "-b", "-id1"])
  let o = _ApxTestWindow(OldChange()); o.tap("n0"); expect(said(), ["new1"])
  let x = _ApxTestWindow(Never10())
  expect(_apxGaps.contains("SwiftUI an update that changes state each time"), true, "it says so")
  x.host.end()
}
struct Receives: View {
  let subject: PassthroughSubject<Int, Never>, held: CurrentValueSubject<String, Never>
  @State var sum = 0
  @State var name = "-"
  @State var n = 0
  @State var just: [Int] = []
  var body: some View {
    VStack(spacing: 0) {
      Text(verbatim: "sum\(sum)").onReceive(subject) { expect(Thread.isMainThread, true); sum += $0 * (n + 1) }
      Text(verbatim: name).onReceive(held) { name = $0 }
      Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }.onReceive(Just(n / 2)) { just.append($0) }
      if n < 3 { Text(verbatim: "here\(just)").onReceive(subject) { _ in log.append("here") } }
    }
  }
}
func receiving() {
  let s = PassthroughSubject<Int, Never>(), h = CurrentValueSubject<String, Never>("held")
  let w = _ApxTestWindow(Receives(subject: s, held: h)); _ = said()
  expect(w.texts, ["sum0", "held", "n0", "here[0]"])
  s.send(1); w.turn(); expect(w.texts[0], "sum1"); expect(said(), ["here"])
  w.tap("n0"); s.send(1); h.send("sent"); w.turn(); expect(w.texts, ["sum3", "sent", "n1", "here[0]"], "the action of the last body")
  w.tap("n1"); expect(w.texts[3], "here[0, 1]", "a publisher that is another one"); w.tap("n2"); _ = said(); s.send(1); w.turn(); expect(said(), [], "a view that is gone"); expect(w.texts, ["sum7", "sent", "n3"])
  Thread.detachNewThread { s.send(10) }
  wait(w, "a value of another thread") { w.texts[0] == "sum47" }
}
struct Tasks: View {
  @State var id = 0
  @State var shown = true
  @State var text = "waits"
  var body: some View {
    VStack(spacing: 0) {
      Text(verbatim: text)
      Button(action: { id += 1 }) { Text(verbatim: "id\(id)") }
      Button(action: { shown = false }) { Text(verbatim: "hide") }
      if shown {
        Text(verbatim: "x").task(id: id) {
          log.append("start\(id)")
          do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { log.append("cancelled\(id)") }
        }
        Text(verbatim: "y").task { try? await Task.sleep(nanoseconds: 5_000_000); text = "done" }
      }
    }
  }
}
/// Turns until it is so, letting tasks of the main actor run.
func wait(_ w: _ApxTestWindow, _ what: String, line: Int = #line, _ f: () -> Bool) {
  let end = Date().addingTimeInterval(10)
  while !f() {
    if Date() > end { failures += 1; print("  line \(line): \(what) did not happen; \(w.texts), \(log)"); return }
    RunLoop.main.run(until: Date().addingTimeInterval(0.002)); w.turn()
  }
}
func tasks() {
  let w = _ApxTestWindow(Tasks())
  wait(w, "the task's text") { w.texts[0] == "done" }
  expect(said(), ["start0"])
  w.tap("id0"); wait(w, "another id") { log.count == 2 }; expect(said().sorted(), ["cancelled1", "start1"], "the action reads the state as it is then")
  w.tap("hide"); wait(w, "cancelled") { !log.isEmpty }; expect(said(), ["cancelled1"])
}
/// State that is written on other threads: every write arrives, and the tree is only touched on the main one.
func threads() {
  struct V: View { @State var n = 0; @StateObject var m = Model(); let got: (Binding<Int>, Model) -> Void; var body: some View { let _ = got($n, m); let _ = expect(Thread.isMainThread, true); Text(verbatim: "n\(n)m\(m.n)") } }
  nonisolated(unsafe) var b: Binding<Int>!, m: Model!
  var w: _ApxTestWindow? = _ApxTestWindow(V { b = $0; m = $1 })
  let lock = NSLock(), group = DispatchGroup()
  for _ in 0 ..< 4 {
    DispatchQueue.global().async(group: group) { for _ in 0 ..< 500 { lock.lock(); b.wrappedValue += 1; m.n += 1; lock.unlock() } }
  }
  while group.wait(timeout: .now()) != .success { w!.turn() }
  // An object tells of a change before it makes it: a body that ran in between runs again a little later (Objects.swift, Again).
  wait(w!, "the last write of each") { w!.texts == ["n2000m2000"] }
  w!.host.end(); w = nil
  b.wrappedValue = 1; expect(b.wrappedValue, 1, "a binding outlives its view")
  expect(_apxGaps.filter { $0.contains("each time") }.count, 1)
  _ = said()
}

// MARK: Structure and modifiers

struct Boxed: ViewModifier {
  let name: String
  @State var seen = 0
  func body(content: Content) -> some View { HStack(spacing: 0) { Button(action: { seen += 1 }) { Text(verbatim: "\(name)\(seen)") }; content } }
}
struct Erased: View {
  @State var n = 0
  var body: some View {
    VStack(spacing: 0) {
      Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
      n < 2 ? AnyView(Row(name: "r")) : AnyView(Text(verbatim: "t"))
      Text(verbatim: "in").modifier(Boxed(name: "b"))
      Group { Text(verbatim: "p"); Text(verbatim: "q") }.padding(n == 0 ? 0 : 1)
    }
  }
}
struct Diagonal: Layout {
  var step: CGFloat
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: step * CGFloat(subviews.count), height: step * CGFloat(subviews.count)) }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (i, s) in subviews.enumerated() { s.place(at: CGPoint(x: b.minX + CGFloat(i) * step, y: b.minY + CGFloat(i) * step), proposal: .unspecified) }
  }
}
func structure() {
  let w = _ApxTestWindow(Erased())
  expect(w.texts, ["n0", "r0-", "b0", "in", "p", "q"])
  w.tap("r0-"); w.tap("b0"); w.tap("n0"); expect(w.texts, ["n1", "r1-", "b1", "in", "p", "q"])
  expect(w.screen.suffix(2), ["p at 19.5,49.5", "q at 19.5,52.5"], "each view of the group has its padding")
  w.tap("n1"); expect(w.texts, ["n2", "t", "b1", "in", "p", "q"])
  let d = _ApxTestWindow(Diagonal(step: 2) { Text(verbatim: "a"); Text(verbatim: "b"); EmptyView(); if true { Text(verbatim: "c") } })
  expect(d.screen, ["a at 17,47", "b at 19,49", "c at 21,51"], "an app's own layout")
}
struct Reversed: _VariadicView_UnaryViewRoot {
  func body(children: _VariadicView.Children) -> some View { VStack(spacing: 0) { ForEach(children.reversed()) { $0 } } }
}
func variadic() {
  struct V: View { @State var n = 1; var body: some View { _VariadicView.Tree(Reversed()) { Text(verbatim: "first"); ForEach(0 ..< n, id: \.self) { Row(name: "\($0).") }; Button(action: { n += 1 }) { Text(verbatim: "more") } } } }
  let w = _ApxTestWindow(V())
  expect(w.texts, ["more", "0.0-", "first"])
  w.tap("0.0-"); w.tap("more"); expect(w.texts, ["more", "1.0-", "0.1-", "first"])
  let tags = _VariadicView.Tree(Tags()) {
    Text(verbatim: "both").tag(11); Text(verbatim: "one").tag(12, includeOptional: false); Text(verbatim: "none")
    // As Xcode 16 writes `tag(13)` into an app.
    Text(verbatim: "two")._trait(TagValueTraitKey<Int>.self, .tagged(13))._trait(TagValueTraitKey<Int?>.self, .tagged(13))
  }
  expect(_ApxTestWindow(tags).texts, ["11 11 ", "12 - ", "- - ", "13 13 "])
}
struct Tags: _VariadicView_MultiViewRoot {
  func said<V>(_ v: TagValueTraitKey<V>.Value) -> String { if case .tagged(let t) = v { "\((t as? Int) ?? 0) " } else { "- " } }
  func body(children: _VariadicView.Children) -> some View { ForEach(children) { Text(verbatim: said($0[TagValueTraitKey<Int>.self]) + said($0[TagValueTraitKey<Int?>.self])) } }
}

// MARK: Preferences, traits

struct Widths: PreferenceKey { static var defaultValue: [Int] { [] }; static func reduce(value: inout [Int], nextValue: () -> [Int]) { value += nextValue() } }
struct Unused: PreferenceKey { static var defaultValue: Int { 3 }; static func reduce(value: inout Int, nextValue: () -> Int) {} }
struct Prefers: View {
  @State var n = 1
  @State var sum = 0
  var body: some View {
    VStack(spacing: 0) {
      Button(action: { n += 1 }) { Text(verbatim: "sum\(sum)") }
      ForEach(0 ..< n, id: \.self) { Text(verbatim: "p").preference(key: Widths.self, value: [$0 + 1]) }
      if n == 3 { Text(verbatim: "q").preference(key: Widths.self, value: [100]).transformPreference(Widths.self) { $0.append(1000) } }
    }
    .onPreferenceChange(Widths.self) { log.append("\($0)"); sum = $0.reduce(0, +) }
    .onPreferenceChange(Unused.self) { log.append("unused\($0)") }
  }
}
func preferences() {
  _ = said()
  let w = _ApxTestWindow(Prefers()); expect(said(), ["unused3", "[1]"]); expect(w.texts[0], "sum1")
  w.tap("sum1"); expect(said(), ["[1, 2]"]); w.tap("sum3"); expect(said(), ["[1, 2, 3, 100, 1000]"]); expect(w.texts[0], "sum1106")
}

// MARK: Layout, worked out by hand on 40 by 100 letters

func t(_ s: String) -> Text { Text(verbatim: s) }
func layout() {
  func at<V: View>(_ v: V) -> [String] { _ApxTestWindow(v).screen }
  expect(at(t("ab")), ["ab at 19,49.5"])
  expect(at(VStack(alignment: .leading, spacing: 2) { t("ab"); t("abcd") }), ["ab at 18,48", "abcd at 18,51"])
  expect(at(VStack(alignment: .trailing, spacing: 0) { t("ab"); t("abcd") }), ["ab at 20,49", "abcd at 18,50"])
  expect(at(VStack { t("a"); t("b") }), ["a at 19.5,45", "b at 19.5,54"], "8 between two views")
  expect(at(HStack(spacing: 0) { t("a"); Spacer(minLength: 0); t("b") }), ["a at 0,49.5", "b at 39,49.5"])
  expect(at(VStack(spacing: 0) { t("a"); Spacer(minLength: 0) }), ["a at 19.5,0"])
  expect(at(HStack(alignment: .top, spacing: 0) { t(String(repeating: "x", count: 50)); t("ab") }), [String(repeating: "x", count: 50) + " at 0,49", "ab at 38,49"], "the short one first, the long one wraps in the rest")
  expect(at(HStack(alignment: .top, spacing: 0) { t(String(repeating: "x", count: 30)).layoutPriority(1); t(String(repeating: "y", count: 30)) }).map { String($0.drop { $0 != " " }) }, [" at 0,48.5", " at 30,48.5"], "by priority")
  expect(at(t("ab").padding(3).frame(width: 20, height: 10, alignment: .topLeading)), ["ab at 13,48"])
  expect(at(t("ab").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)), ["ab at 38,99"])
  expect(at(t("ab").frame(maxWidth: 10, alignment: .leading)), ["ab at 15,49.5"])
  expect(at(t("ab").frame(minWidth: 30, alignment: .trailing)), ["ab at 33,49.5"])
  expect(at(t("ab").padding(.leading, 6).padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))), ["ab at 22,47.5"])
  expect(at(ZStack(alignment: .bottomTrailing) { t("abcd").frame(height: 5); t("x") }), ["abcd at 18,49.5", "x at 21,51.5"])
  expect(at(ZStack { t("1").zIndex(1); t("2"); t("3").zIndex(-1) }).map { $0.prefix(1) }, ["3", "2", "1"], "the higher in front")
  expect(at(t("ab").frame(width: 10, alignment: .leading).environment(\.layoutDirection, .rightToLeft)), ["ab at 23,49.5"], "from the right")
  expect(at(HStack(spacing: 1) { t("ab"); t("c") }.environment(\.layoutDirection, .rightToLeft)), ["ab at 20,49.5", "c at 18,49.5"])
  let w = _ApxTestWindow(t(String(repeating: "x", count: 30))); w.size = CGSize(width: 10, height: 20); w.turn()
  expect(w.screen, [String(repeating: "x", count: 30) + " at 0,8.5"], "another size of the window")
}

// MARK: Text, buttons, animation

struct Pressed: ButtonStyle { @Environment(\.accent) var accent; func makeBody(configuration: Configuration) -> some View { HStack(spacing: 0) { Text(verbatim: accent); configuration.label } } }
struct Trigger: PrimitiveButtonStyle { func makeBody(configuration: Configuration) -> some View { VStack(spacing: 0) { Button(configuration); Button(action: { configuration.trigger(); configuration.trigger() }) { Text(verbatim: "twice") } } } }
struct Buttons: View {
  @State var n = 0
  @State var off = false
  var body: some View {
    VStack(spacing: 0) {
      Button("n \(n)") { n += 1 }.disabled(off)
      Button("off", role: .destructive) { withAnimation(.linear(duration: 2)) { off.toggle() } }
      Button("s") { n += 10 }.buttonStyle(Pressed()).environment(\.accent, "=")
      Button("t") { n += 100 }.buttonStyle(Trigger())
      Button("p") { n = 0 }.buttonStyle(.borderedProminent).foregroundStyle(.red).padding(.leading, off ? 4 : 0)
    }
  }
}
func buttons() {
  let w = _ApxTestWindow(Buttons())
  expect(w.texts, ["n 0", "off", "=", "s", "t", "twice", "p"])
  w.tap("n 0"); w.tap("s"); w.tap("t"); w.tap("twice"); expect(w.texts[0], "n 311")
  w.tap("off"); w.wait(1.9); expect(w.isMoving, true, "for 2 s"); w.wait(0.2); expect(w.isMoving, false); w.tap("n 311"); expect(w.texts[0], "n 311", "disabled")
  w.tap("off"); w.tap("n 311"); expect(w.texts[0], "n 312"); w.close()
}
func texts() {
  func screen(_ v: some View, _ change: (inout EnvironmentValues) -> Void = { _ in }) -> [String] { var e = EnvironmentValues(); change(&e); return _ApxTestWindow(v, e).screen }
  let long = Text(verbatim: String(repeating: "x", count: 90))
  expect(screen(VStack(spacing: 0) { long.lineLimit(1); Text(verbatim: "below") }).last, "below at 17.5,50", "two lines in the middle of 100")
  expect(screen(VStack(spacing: 0) { long.environment(\.lineLimit, 2); Text(verbatim: "below") }).last, "below at 17.5,50.5")
  expect(screen(VStack(spacing: 0) { long; Text(verbatim: "below") }).last, "below at 17.5,51")
  expect(_ApxTestWindow(Text("Up \(1)").textCase(.uppercase)).texts, ["UP 1"])
  expect(_ApxTestWindow(VStack { Text("\(1234567) \(1234.5, specifier: "%.1f")"); Text("\(1234.5, specifier: "%.1f")").environment(\.locale, Locale(identifier: "de_DE")) }.environment(\.locale, Locale(identifier: "en_US"))).texts,
         ["1,234,567 1,234.5", "1.234,5"], "numbers as the locale has them")
  func s(_ t: Text) -> String { _ApxTestWindow(t).texts.joined(separator: "|") }
  let n = 3, d = 2.5, name = "A%B"
  expect(s(Text("plain 100%")), "plain 100%")
  expect(s(Text("\(n) of \(name), \(d, specifier: "%.2f") 100%")), "3 of A%B, 2.50 100%")
  expect(s(Text("a ") + Text("\(Text(verbatim: "b").bold()) c")), "a b c")
  expect(s(Text(LocalizedStringKey("%@"))), "%@", "a key without values is no format")
  expect(Text("a \(n)") == Text("a \(n)"), true); expect(Text("a \(n)") == Text("a \(n + 1)"), false); expect(Text("a").bold() == Text("a"), false)
}

// MARK: Rows on demand

nonisolated(unsafe) var bodies = 0
struct LazyRow: View {
  let i: Int
  @State private var taps = 0
  var body: some View { bodies += 1; return Button(action: { taps += 1 }) { Text(verbatim: "r\(i) \(taps)") } }
}
struct Thousand: View {
  @State var rows = Array(0 ..< 1000)
  @State var n = 0
  var body: some View {
    ScrollViewReader { p in
      VStack(spacing: 0) {
        Button(action: { p.scrollTo(500, anchor: .top) }) { Text(verbatim: "to500") }
        Button(action: { p.scrollTo(0) }) { Text(verbatim: "to0") }
        Button(action: { rows.remove(at: 1) }) { Text(verbatim: "drop") }
        Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
        ScrollView { LazyVStack(spacing: 0) { ForEach(rows, id: \.self) { i in LazyRow(i: i).onAppear { if i == 500 { log.append("500 is seen") } } } } }
      }
    }
  }
}
struct Heads: View {
  var body: some View {
    ScrollView { LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) { ForEach(0 ..< 3) { s in Section(header: Text(verbatim: "H\(s)"), footer: Text(verbatim: "F\(s)")) { ForEach(0 ..< 2) { Text(verbatim: "c\(s)\($0)") } } } } }
  }
}
func rowsOnDemand() {
  bodies = 0
  let w = _ApxTestWindow(Thousand())
  expect(bodies < 110, true, "\(bodies) bodies for the 100 rows that are seen of 1000"); expect(w.texts.contains("r0 0"), true); expect(w.texts.contains("r999 0"), false)
  w.tap("r0 0"); expect(w.texts.contains("r0 1"), true)
  bodies = 0; w.tap("n0"); expect(bodies, 0, "bodies of rows for a change beside them")
  w.tap("to500"); expect(w.texts.contains("r500 0"), true, "scrolled to it"); expect(w.texts.contains("r0 1"), false); expect(said(), ["500 is seen"])
  w.tap("to0"); expect(w.texts.contains("r0 1"), true, "the state is kept out of sight"); expect(w.texts.contains("r500 0"), false)
  bodies = 0; w.tap("drop"); expect(w.texts.contains("r1 0"), false); expect(w.texts.contains("r0 1"), true); expect(bodies < 5, true, "\(bodies) bodies for one row that goes")
}
struct UnderHead: View {
  @State var n = 1000
  var body: some View {
    ScrollViewReader { p in
      VStack(spacing: 0) {
        Button(action: { p.scrollTo("list", anchor: .top) }) { Text(verbatim: "down") }
        Button(action: { n += 1 }) { Text(verbatim: "more") }
        ScrollView { VStack(spacing: 0) { Text(verbatim: "head").frame(height: 500); LazyVStack(spacing: 0) { ForEach(0 ..< n, id: \.self) { i in Text(verbatim: "k\(columns(i))") } }.id("list") } }
      }
    }
  }
}
func underHead() {
  let w = _ApxTestWindow(UnderHead())
  w.tap("down"); expect([w.texts.contains("k0"), w.texts.contains("k97")], [true, true])
  columnsMade = []; w.tap("more"); expect(columnsMade.max()! < 200, true, "only rows in sight are made, not row \(columnsMade.max()!)")
}
func grabbed() {
  let w = _ApxTestWindow(Asks())
  func first() -> Int { Int(w.texts.filter { $0.hasPrefix("r") }[0].dropFirst(1).split(separator: " ")[0])! }
  _ApxTestWindow.scrollsStop = true; defer { _ApxTestWindow.scrollsStop = false }
  w.tap("n0"); w.tap("to500"); w.wait(0.1); let way = first(); expect(way > 100 && way < 400, true, "on its way, at \(way)")
  w.drag(-20); w.wait(1); expect(first(), way + 20, "the finger took it"); w.tap("n1"); expect(first(), way + 20, "and nothing takes it back")
}
struct Asks: View {
  @State var n = 0
  var body: some View {
    ScrollViewReader { p in
      VStack(spacing: 0) {
        Button(action: { withAnimation { p.scrollTo(500, anchor: .top) } }) { Text(verbatim: "to500") }
        Button(action: { n += 1 }) { Text(verbatim: "n\(n)") }
        ScrollView { LazyVStack(spacing: 0) { ForEach(0 ..< 1000 + n, id: \.self) { i in Text(verbatim: "r\(i) ") } } }
      }
    }
  }
}
func lazyPlaces() {
  let h = _ApxTestWindow(Heads()); h.size = CGSize(width: 40, height: 1000); h.turn()
  expect(h.texts, ["c00", "c01", "F0", "c10", "c11", "F1", "c20", "c21", "F2", "H0", "H1", "H2"], "pinned headers are in front")
  func grid(_ g: GridItem...) -> [String] { let w = _ApxTestWindow(ScrollView { LazyVGrid(columns: g, spacing: 0) { ForEach(0 ..< 4) { i in Text(verbatim: "g\(i)").frame(maxWidth: .infinity, alignment: .leading) } } }); return w.screen.map { String($0.split(separator: " ")[2]) } }
  let two = grid(GridItem(.flexible(), spacing: 0), GridItem(.flexible(), spacing: 0)).map { $0.split(separator: ",")[0] }
  expect(two, ["0", "20", "0", "20"], "flexible columns")
  expect(grid(GridItem(.adaptive(minimum: 10), spacing: 0)).map { $0.split(separator: ",")[0] }, ["0", "10", "20", "30"], "as many as fit")
  expect(grid(GridItem(.fixed(15), spacing: 0), GridItem(.flexible(), spacing: 0)).map { $0.split(separator: ",")[0] }, ["0", "15", "0", "15"], "a fixed one first")
}
struct FromTheRight: View {
  @State var n = 100
  var body: some View {
    ScrollViewReader { p in
      VStack(spacing: 0) {
        Button(action: { p.scrollTo(50) }) { Text(verbatim: "to50") }
        Button(action: { p.scrollTo(0) }) { Text(verbatim: "to0") }
        Button(action: { n = 200 }) { Text(verbatim: "more") }
        ScrollView(.horizontal) { LazyHStack(spacing: 0) { ForEach(0 ..< n, id: \.self) { i in Text(verbatim: "k\(columns(i))").frame(width: 10) } } }
      }
    }.environment(\.layoutDirection, .rightToLeft)
  }
}
nonisolated(unsafe) var columnsMade: Set<Int> = []
func columns(_ i: Int) -> Int { columnsMade.insert(i); return i }
/// A row of columns from right to left begins at its right end, where the first ones are made.
func turned() {
  let w = _ApxTestWindow(FromTheRight())
  func has(_ s: String...) -> [Bool] { s.map(w.texts.contains) }
  expect(has("k0", "k3", "k50", "k99"), [true, true, false, false], "it begins with the first")
  w.tap("to50"); expect(has("k0", "k50", "k99"), [false, true, false], "scrolled to it")
  w.tap("more"); expect(has("k0", "k50", "k149", "k199"), [false, true, false, false], "more at the end moves nothing")
  w.tap("to0"); expect(has("k0", "k50"), [true, false], "and back")
  let v = _ApxTestWindow(FromTheRight());
  v.tap("to50"); v.tap("to0"); columnsMade = []; v.tap("more"); expect(v.texts.contains("k0"), true); expect(columnsMade.max()! < 60, true, "with more columns only those in sight are made, not \(columnsMade.sorted())")
}

@main struct Main {
  static func main() {
    let all: [(String, () -> Void)] = [
      ("state and identity", stateAndIdentity), ("bindings", bindings), ("nested properties", nestedProperties), ("observable objects", observableObjects),
      ("observation", observation), ("observation in closures", observationInClosures),
      ("observation from threads", observationFromThreads), ("observation memory", observationMemory), ("actions", actions), ("receiving", receiving), ("tasks", tasks), ("threads", threads), ("structure", structure), ("variadic", variadic),
      ("preferences", preferences), ("layout", layout), ("buttons", buttons), ("texts", texts),
      ("rows on demand", rowsOnDemand), ("lazy places", lazyPlaces), ("from right to left", turned), ("under a heading", underHead), ("a grabbed scroll", grabbed),
      ("curves", curves), ("animation", animation), ("completion", completion), ("animated values", animatedValues), ("transitions", transitions), ("matched", matched),
      ("phases", phases), ("keyframes", keyframes),
    ] + layoutTests + equalityTests + lifetimeTests + rotorTests + directionTests + recentTests + dragTests + countTests
    let only = CommandLine.arguments.dropFirst()
    for (name, f) in all where only.isEmpty || only.contains(name) {
      let before = failures
      f(); print(failures == before ? "ok" : "FAILED", name)
    }
    let expected: Set = ["SwiftUI an update that changes state each time"]
    expect(Set(_apxGaps).subtracting(expected), [], "gaps")
    exit(failures == 0 ? 0 : 1)
  }
}

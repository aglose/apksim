// Who is told what when: nodes that went, values that are lent, ends of animations, loops. And all kinds of views made and dropped at random,
// after which nothing of them may be left. `App-O "coming and going"` runs that alone; SEED and STEPS in the environment try others.
import Combine
import Foundation
import SwiftUI

// MARK: One at a time

private struct Going: View {
  let step: Int
  var body: some View { ScrollView { LazyVStack(spacing: 0) { ForEach(0 ..< (step % 2) * 3, id: \.self) { Text(verbatim: "r\($0)") }.id(step) } } }
}
/// A ForEach without rows is freed, and the next one may stand at its address: it has rows of its own.
func rowsOfAnother() {
  let w = _ApxTestWindow(Going(step: 0))
  var wrong = 0
  for i in 1 ... 300 { w.set(Going(step: i)); if w.texts != (i % 2 == 0 ? [] : ["r0", "r1", "r2"]) { wrong += 1 } }
  expect(wrong, 0, "times that the rows were those of another one")
}

func noStep() {
  let w = _ApxTestWindow(VStack(spacing: 0) {
    TimelineView(.animation(minimumInterval: 0)) { _ in Text(verbatim: "a") }
    TimelineView(.periodic(from: Date(), by: 0)) { _ in Text(verbatim: "b") }
    TimelineView(.periodic(from: Date(timeIntervalSinceNow: -60), by: 1e-9)) { _ in Text(verbatim: "c") }
  })
  for _ in 0 ..< 3 { Thread.sleep(forTimeInterval: 0.01); w.wait(0.1) }
  expect(w.texts, ["a", "b", "c"], "a schedule without a step does not hold up everything"); w.close()
}

private struct Kept: View { @State var n = 0.0; let got: (Binding<Double>) -> Void; var body: some View { let _ = got($n); Text(verbatim: "x").padding(.leading, n) } }
/// The screen goes before the change is on it: the end of its animation is told all the same.
func goneBefore() {
  var b: Binding<Double>!, done = 0
  let other = _ApxTestWindow(Text(verbatim: "other"))
  var w: _ApxTestWindow? = _ApxTestWindow(Kept { b = $0 })
  withAnimation(.linear(duration: 1)) { b.wrappedValue = 5 } completion: { done += 1 }
  expect(done, 0); w = nil; other.turn(); expect(done, 1, "gone before the turn")
  w = _ApxTestWindow(Kept { b = $0 })
  withAnimation(.linear(duration: 1)) { b.wrappedValue = 5 } completion: { done += 1 }
  w!.wait(0.2); expect(done, 1); w = nil; other.wait(0.2); expect(done, 2, "gone on the way")
}

nonisolated(unsafe) private var styled: [Bool] = []
private struct Told: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { let _ = styled.append(c.isPressed); c.label.padding(.leading, c.isPressed ? 1 : 0) } }
/// The finger is lifted from a button whose page has gone meanwhile.
func liftedLate() {
  styled = []
  var w: _ApxTestWindow? = _ApxTestWindow(Button {} label: { Text(verbatim: "b") }.buttonStyle(Told()))
  let hold = w!.hold("b")
  hold(true); w!.turn(); expect(styled, [false, true])
  w = nil; hold(false); expect(styled, [false, true], "nothing is made for a page that is gone")
}

private struct Moving: View, Animatable { var n: Double; var animatableData: Double { get { n } set { n = newValue } }; var body: some View { Text(verbatim: "n\(Int(n.rounded()))") } }
/// What repeats for ever ends with the next change, and whoever is told of that gives the same view another value there and then.
func toldWithin() {
  let w = _ApxTestWindow(Moving(n: 0)), e = EnvironmentValues()
  var log: [String] = []
  withAnimation(.linear(duration: 1).repeatForever()) { w.host.set(Moving(n: 10), e) } completion: { log.append("told"); w.host.set(Moving(n: 30), e) }
  w.turn(); w.wait(0.3)
  withAnimation(.linear(duration: 0.5)) { w.host.set(Moving(n: 20), e) }
  log.append("set"); w.turn(); w.wait(1)
  expect(w.texts, ["n30"]); expect(log.sorted(), ["set", "told"]); w.close()
}

/// The app's own animation, which is lent the state that it keeps. It sets the root while it runs.
private struct Meddles: CustomAnimation {
  let meddle: () -> Void
  static func == (a: Meddles, b: Meddles) -> Bool { true }
  func hash(into h: inout Hasher) {}
  private func half<V: VectorArithmetic>(_ v: V, _ by: Double) -> V { var v = v; v.scale(by: by); return v }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { meddle(); return time < 0.5 ? half(value, time * 2) : nil }
}
func meddling() {
  var w: _ApxTestWindow!, times = 0
  w = _ApxTestWindow(Moving(n: 0))
  let a = Animation(Meddles { times += 1; if times == 3 { w.host.set(Moving(n: 40), EnvironmentValues()) } })
  withAnimation(a) { w.host.set(Moving(n: 10), EnvironmentValues()) }
  w.turn(); w.wait(2); expect(w.texts, ["n40"]); expect(times >= 3, true, "\(times)"); w.close()
}

/// The kit, a timer or the app asks a node of a tree that is no more: it does nothing, and above all asks no host.
func askedLate() {
  var nodes: [_ApxNode] = []
  var w: _ApxTestWindow? = _ApxTestWindow(VStack(spacing: 0) {
    GeometryReader { g in Text(verbatim: "g\(g.frame(in: .global).minX)") }
    Button("b") {}
    ScrollView { LazyVStack { ForEach(0 ..< 9) { Text(verbatim: "\($0)") } } }
    Text(verbatim: "p").overlay { Color.clear }.animation(.default, value: 1)
  })
  w!.host.visit { nodes.append($0) }
  w = nil
  let others = (0 ..< 20).map { _ in _ApxTestWindow(Text(verbatim: "o")) }                  // where the host was
  let turns = others.map { $0.host.rounds }
  for n in nodes { n.sizeChanged(); n.viewsChanged(); n.invalidate(); n.place(CGRect(x: 1, y: 2, width: 3, height: 4)) }
  for o in others { o.turn() }
  expect(nodes.count > 10, true); expect(nodes.contains { $0.isAlive }, false); expect(others.map { $0.host.rounds }, turns, "nobody else was asked")
}

private struct Shuts: View {
  @State var on = true
  let told: () -> Void
  var body: some View { if on { ScrollView { Text(verbatim: "x").frame(height: 500) }.onScrollPhaseChange { _, _ in on = false; told() } } else { Text(verbatim: "gone") } }
}
/// The app takes the scroll view away under the finger.
func shutWhileScrolled() {
  var w: _ApxTestWindow!, told = 0
  w = _ApxTestWindow(Shuts { told += 1; w.turn() })
  w.drag(-20); expect(w.texts, ["gone"]); expect(told, 1, "times that the phase was told, of which the view saw one")
}

private final class Knob: ObservableObject { @Published var n = 0; @Published var other = 0 }
private struct Far: View {
  @ObservedObject var knob: Knob
  private var on: Bool { knob.n % 2 == 0 }
  @ViewBuilder private var part: some View { if on { Text(verbatim: "a").padding(1) } else { Text(verbatim: "b").padding(1) } }
  var body: some View {
    ScrollView { LazyVStack(spacing: 0) {
      Group { if on { Text(verbatim: "a") } else { Text(verbatim: "b") } }.padding(1)
      Grid { GridRow { part; part }.padding(1) }
      ScrollView(.horizontal) { LazyHStack { Section { part } header: { part }; ForEach(0 ..< 3 - knob.n % 2, id: \.self) { _ in part } } }.frame(height: 3)
      ViewThatFits { part; Text(verbatim: "wide") }
      ForEach(0 ..< 1000) { Text(verbatim: "\($0)") }
    } }.frame(height: 10)
  }
}
/// Rows out of sight, and what stands in them, are not laid out: what went from them is not kept until they are.
func farAway() {
  let knob = Knob(), w = _ApxTestWindow(Far(knob: knob))
  w.drag(-500); expect(w.texts.contains("a"), false)
  var seen: [Known] = []
  for _ in 0 ..< 5 { w.host.visit { seen.append(Known(node: $0, name: "\(type(of: $0))")) }; knob.n += 1; w.turn() }
  expect(Set(seen.filter { $0.node?.isAlive == false }.map(\.name)).sorted(), [], "ended and not freed")
  w.drag(500); expect(w.texts.filter { $0 == "b" }.count > 3, true, "seen again: \(w.texts.prefix(12))"); expect(w.texts.contains("a"), false); w.close()
}

private struct Inner: View { @ObservedObject var knob: Knob; var body: some View { Text(verbatim: "i\(knob.n)") } }
private struct Hears: View {
  let knob: Knob
  var body: some View { VStack(spacing: 0) { Shows(knob: knob); Group(subviews: Inner(knob: knob)) { all in ForEach(all) { $0 } } } }
}
private struct Shows: View { @ObservedObject var knob: Knob; var body: some View { Moving(n: Double(knob.other)) } }
/// A change that asks for more while it is taken in, as views of views do: that is over with it, and not mixed with the next change.
func toldWithTheSame() {
  let knob = Knob(), w = _ApxTestWindow(Hears(knob: knob))
  var told = 0
  withAnimation(.linear(duration: 0.5), completionCriteria: .removed) { knob.n = 3 } completion: { told += 1 }
  w.turn(); w.wait(2); expect(told, 1); expect(w.texts, ["n0", "i3"])
  knob.other = 20; w.turn(); expect(w.texts, ["n20", "i3"], "at once"); w.close()
}

private struct Rounds: View { @ObservedObject var knob: Knob; var body: some View { PhaseAnimator([0.0, 10.0]) { Moving(n: $0 + Double(knob.n)) } animation: { _ in .spring(duration: 0.5) } } }
/// The rounds of a PhaseAnimator go on with the spring of the app's change: whoever waits for that does not wait for ever.
func toldBesideRounds() {
  let knob = Knob(), w = _ApxTestWindow(Rounds(knob: knob))
  var told = 0
  w.wait(0.3); withAnimation(.spring(duration: 0.5), completionCriteria: .removed) { knob.n = 5 } completion: { told += 1 }
  w.wait(8); expect(told, 1); w.close()
}

private struct Goes: View {
  @ObservedObject var knob: Knob
  var body: some View { VStack(spacing: 0) { Text(verbatim: "s"); if knob.n == 0 { Grows(knob: knob).transition(.opacity) } } }
}
private struct Grows: View {
  @ObservedObject var knob: Knob
  var body: some View { LazyVStack(spacing: 0) { ForEach(0 ..< 1 + knob.n, id: \.self) { Text(verbatim: "l\($0)") } } }
}
/// What is on its way out keeps its place, also when it finds itself to be larger than that.
func largerThanItsPlace() {
  let knob = Knob(), w = _ApxTestWindow(Goes(knob: knob)), before = w.host.rounds
  withAnimation(.linear(duration: 0.5)) { knob.n = 5 }
  w.turn(); expect(w.isBusy, false, "a turn that never ends"); expect(w.host.rounds - before < 10, true, "\(w.host.rounds - before) rounds")
  w.wait(1); expect(w.texts, ["s"]); w.close()
}

private struct Narrow: View {
  @ObservedObject var knob: Knob
  var body: some View { HStack(spacing: 0) { ScrollView(.horizontal) { LazyHStack(spacing: 0) { ForEach(0 ..< 40) { Text(verbatim: "\($0)") } } }; Text(verbatim: "t") }.frame(width: knob.n == 0 ? 30 : 0, height: 3) }
}
/// A spring takes a size beyond nothing for a while.
func beyondNothing() {
  let knob = Knob(), w = _ApxTestWindow(Narrow(knob: knob))
  withAnimation(.spring(duration: 0.8, bounce: 0.8)) { knob.n = 1 }
  w.turn(); w.wait(3); knob.n = 0; w.turn(); expect(w.texts.contains("0"), true, "\(w.texts)"); w.close()
}

// MARK: All at once

/// Numbers that are the same each time.
private struct Dice: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
  mutating func roll(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
private final class Spec: ObservableObject, Identifiable {
  static let kinds = 40
  let id: Int, kind: Int
  @Published var n = 0
  @Published var inside: [Spec]
  init(_ i: Int, _ k: Int, _ c: [Spec]) { id = i; kind = k; inside = c }
  var all: [Spec] { [self] + inside.flatMap(\.all) }
}
nonisolated(unsafe) private var living = 0, appeared = 0, pressed = 0
private final class Token: ObservableObject { @Published var n = 0; init() { living += 1 }; deinit { living -= 1 } }
private struct Height: PreferenceKey { static var defaultValue: CGFloat { 0 }; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) } }
private struct Stairs: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.reduce(.zero) { let z = $1.sizeThatFits(.unspecified); return CGSize(width: $0.width + z.width, height: $0.height + z.height) } }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var p = b.origin
    for s in subviews { let z = s.sizeThatFits(.unspecified); s.place(at: p, proposal: .unspecified); p.x += z.width; p.y += z.height }
  }
}
private struct Slides: ViewModifier { let x: Double; func body(content: Content) -> some View { content.padding(.leading, x) } }
/// State of each kind that a view can have, and what it does when it comes and goes.
private struct Holds: View {
  @ObservedObject var spec: Spec
  @StateObject private var token = Token()
  @State private var n = 0
  @Namespace private var space
  var body: some View {
    let _ = space
    Button { n += 1; token.n += 1; spec.n += 1; pressed += 1 } label: { Text(verbatim: "t\(spec.id)") }
      .onAppear { appeared += 1; n += 1 }
      .onDisappear { appeared -= 1; n += 1 }
      .onChange(of: spec.n) { token.n += 1 }
      .onReceive(token.$n) { if $0 > 3 { n = $0 } }
      .task(id: spec.n) { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
  }
}
private struct Any1: View {
  @ObservedObject var s: Spec
  let space: Namespace.ID
  @ViewBuilder private var each: some View { ForEach(s.inside) { Any1(s: $0, space: space) } }
  private var on: Bool { s.n % 2 == 0 }
  /// All of one type, so that another kind at the same place is another view.
  var body: some View { AnyView(view) }
  private var view: any View {
    switch s.kind {
    case 0: return Holds(spec: s)
    case 1: return VStack(spacing: 0) { Holds(spec: s); each }
    case 2: return HStack(spacing: 0) { each; Spacer(minLength: 0); Text(verbatim: "h\(s.n)") }
    case 3: return ZStack { each; Text(verbatim: "z").zIndex(Double(s.n % 3) - 1) }
    case 4: return Group { if on { each } else { Holds(spec: s) } }
    case 5: return ScrollView { VStack(spacing: 0) { each; Color.clear.frame(height: 200) } }.frame(height: 10)
    case 6: return ScrollView { LazyVStack(spacing: 0) { each; ForEach(0 ..< 30 * (s.n % 3), id: \.self) { i in Text(verbatim: "l\(i)").onAppear { appeared += 1 }.onDisappear { appeared -= 1 } } } }.frame(height: 12)
    case 7: return ScrollView { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.adaptive(minimum: 5))]) { Section { each } header: { Text(verbatim: "head") }; ForEach(0 ..< 20) { Text(verbatim: "\($0 + s.n)") } } }.frame(height: 12)
    case 8: return GeometryReader { g in VStack(spacing: 0) { Text(verbatim: "\(g.frame(in: .global).minY) \(g.size.width)"); each } }.frame(height: 6)
    case 9: return PhaseAnimator([0.0, 2.0, 1.0], trigger: s.n) { (x: Double) in each.padding(.leading, x) } animation: { _ in .linear(duration: 0.3) }
    case 10: return PhaseAnimator([0.0, 1.0]) { Moving(n: $0) }
    case 11: return KeyframeAnimator(initialValue: 0.0, trigger: s.n) { x in VStack(spacing: 0) { Moving(n: x); each } } keyframes: { _ in LinearKeyframe(3.0, duration: 0.2); CubicKeyframe(0.0, duration: 0.2) }
    case 12: return TimelineView(.animation) { _ in each }
    case 13: return TimelineView(.periodic(from: Date(), by: 0.5)) { _ in Holds(spec: s) }
    case 14: return VStack(spacing: 0) { if on { each.transition(.move(edge: .leading)) } else { Text(verbatim: "off").transition(.opacity.combined(with: .scale)) } }
    case 15: return VStack(spacing: 0) { if on { Holds(spec: s).transition(.asymmetric(insertion: .identity, removal: .slide.animation(.linear(duration: 0.4)))) } }.animation(.linear(duration: 0.3), value: s.n)
    case 16: return VStack(spacing: 0) { Text(verbatim: "m").matchedGeometryEffect(id: s.n % 3, in: space, isSource: on); each }
    case 17: return Group { if on { Text(verbatim: "a").matchedGeometryEffect(id: "one", in: space) } else { HStack { Spacer(); Text(verbatim: "b").matchedGeometryEffect(id: "one", in: space) } } }
    case 18: return each.preference(key: Height.self, value: CGFloat(s.n)).onPreferenceChange(Height.self) { if $0 > 1000 { s.n = 0 } }
    case 19: return Text(verbatim: "o").overlay { each }.background { Text(verbatim: "\(s.n)") }
    case 20: return each.overlayPreferenceValue(Height.self) { Text(verbatim: "pref\($0)") }
    case 21: return ViewThatFits { Text(verbatim: String(repeating: "w", count: 30 * (s.n % 3))); VStack(spacing: 0) { Text(verbatim: "f"); each } }
    case 22: return Grid { GridRow { Text(verbatim: "g"); each }; GridRow { Holds(spec: s) } }
    case 23: return AnyLayout(on ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout()))({ each })
    case 24: return Stairs()({ each; Text(verbatim: "d") }).animation(.linear(duration: 0.2), value: s.n)
    case 25: return Group(subviews: each) { all in ForEach(all.prefix(1 + s.n % 3)) { $0 }; Text(verbatim: "of \(all.count)") }
    case 26: return VStack(spacing: 0) { Section { each } header: { Text(verbatim: "sh") } footer: { Text(verbatim: "sf\(s.n)") } }
    case 27: return VStack(spacing: 0) { Holds(spec: s).id(s.n); each.id(s.n / 2) }
    case 28: return ScrollView { each.containerRelativeFrame(.horizontal) { w, _ in w / 2 } }.frame(height: 5)
    case 29: return ScrollView { LazyVStack { each }.scrollTargetLayout() }.onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > 3 }) { _, _ in s.n += s.n < 50 ? 2 : 0 }.onScrollPhaseChange { _, _ in pressed += 1 }.frame(height: 5)
    case 30: return ScrollViewReader { p in ScrollView { LazyVStack(spacing: 0) { ForEach(0 ..< 100) { Text(verbatim: "s\($0)") } } }.frame(height: 5).onChange(of: s.n) { p.scrollTo((s.n * 37) % 100, anchor: .top) } }
    case 31: return each.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in if h > 1000 { s.n = 0 } }
    case 32: return Moving(n: Double(s.n * 5)).animation(.linear(duration: 0.4), value: s.n).transaction { if s.n % 4 == 0 { $0.animation = nil } }
    case 33: return each.modifier(Slides(x: Double(s.n % 5))).animation(.spring(duration: 0.4), value: s.n)
    case 34: return Holds(spec: s).safeAreaInset(edge: .top) { each }
    case 35: return each.onScrollVisibilityChange { _ in pressed += 1 }
    case 36: return LazyHStack { each; Text(verbatim: "x") }
    case 37: return ForEach(s.inside) { x in Section(isExpanded: .constant(s.n % 3 != 0)) { Any1(s: x, space: space) } header: { Text(verbatim: "e") } }
    case 38: return each.environment(\.accent, "\(s.n)").environmentObject(s)
    default: return ScrollView(.horizontal) { LazyHStack { each; ForEach(0 ..< 10) { Text(verbatim: "c\($0)") } } }.frame(height: 4).coordinateSpace(name: s.n)
    }
  }
}
private struct Everything: View {
  @ObservedObject var top: Spec
  @Namespace var space
  var body: some View { VStack(spacing: 0) { ForEach(top.inside) { Any1(s: $0, space: space).transition(.opacity) } } }
}
private struct Known { weak var node: _ApxNode?; let name: String }

/// A hundred times ten steps: each makes, drops, moves or changes something, in a turn of its own, in one with others, or in the middle of
/// what moves. At the end of the hundred all is still, and what is not in the tree is not in memory either.
func comingAndGoing() {
  let env = ProcessInfo.processInfo.environment, steps = env["STEPS"].flatMap(Int.init) ?? 2000
  for seed in env["SEED"].flatMap(UInt64.init).map({ [$0] }) ?? [9, 17, 48, 68, 74] where failures == 0 { comingAndGoing(seed, steps) }       // each found something once
}
private func comingAndGoing(_ seed: UInt64, _ steps: Int) {
  var dice = Dice(state: seed), last = 0, asked = 0, told = 0
  func make(_ deep: Int) -> Spec { last += 1; let i = last, k = dice.roll(Spec.kinds); return Spec(i, k, deep == 0 ? [] : (0 ..< dice.roll(4)).map { _ in make(deep - 1) }) }
  living = 0; appeared = 0; pressed = 0
  let top = Spec(0, 0, [])
  var w: _ApxTestWindow? = _ApxTestWindow(Everything(top: top)), seen: [ObjectIdentifier: Known] = [:], loops = 0, most = 0
  func look() { w!.host.visit { seen[ObjectIdentifier($0)] = Known(node: $0, name: "\(type(of: $0))") }; most = max(most, seen.count) }
  /// What is over but still there, by its type.
  func left(_ all: Bool) -> [String] { Set(seen.values.filter { $0.node.map { all || !$0.isAlive } ?? false }.map(\.name)).sorted() }
  for step in 0 ..< steps {
    let change: () -> Void = {
      for _ in 0 ... dice.roll(3) {
        let all = top.all, s = all[dice.roll(all.count)]
        switch dice.roll(9) {
        case 0, 1: if all.count < 60 { s.inside.insert(make(2), at: dice.roll(s.inside.count + 1)) } else { top.inside.removeFirst() }
        case 2: if !s.inside.isEmpty { s.inside.remove(at: dice.roll(s.inside.count)) }
        case 3: s.inside.shuffle(using: &dice)
        case 4: if top.inside.count > 6 { top.inside.removeAll { $0.id % 2 == step % 2 } } else { top.inside.append(make(3)) }
        default: s.n += 1
        }
      }
    }
    if dice.roll(2) == 0 {
      let a: [Animation] = [.linear(duration: 0.3), .spring(duration: 0.5, bounce: 0.3), .default, .linear(duration: 0.2).repeatCount(2), .linear(duration: 0.2).delay(0.2)]
      asked += 1; withAnimation(a[dice.roll(a.count)], completionCriteria: dice.roll(2) == 0 ? .removed : .logicallyComplete, change) { told += 1 }
    } else { change() }
    switch dice.roll(6) {
    case 0: break                                             // with the next one
    case 1: w!.wait(Double(1 + dice.roll(5)) / 10)
    case 2: w!.drag(CGFloat(dice.roll(41) - 20))
    case 3: w!.size = CGSize(width: 20 + dice.roll(40), height: 40 + dice.roll(100)); w!.turn()
    case 4: w!.turn(); if let b = w!.texts.first(where: { $0.hasPrefix("t") }) { w!.tap(b) }
    default: w!.turn()
    }
    if w!.isBusy && dice.roll(2) == 0 { w!.turn(); if w!.isBusy { loops += 1 } }
    look()
    if step % 100 == 99 {
      w!.wait(4); RunLoop.main.run(until: Date().addingTimeInterval(0.01)); w!.turn(); look()
      expect(left(false), [], "ended and not freed after step \(step) of seed \(seed)"); expect(told, asked, "ends of animations told after step \(step) of seed \(seed)")
      seen = seen.filter { $0.value.node != nil }
      if failures > 0 { break }
    }
  }
  expect(loops, 0, "changes that never came to rest"); expect(most > 1000 || steps < 1000, true, "\(most) nodes of seed \(seed)")
  top.inside = []; w!.turn(); w!.wait(4); RunLoop.main.run(until: Date().addingTimeInterval(0.05)); w!.turn()
  expect(living, 0, "objects of the views"); expect(appeared, 0, "came, less those that went"); expect(w!.texts, [])
  top.inside = (0 ..< 5).map { _ in make(3) }; asked += 1; withAnimation(.linear(duration: 1)) { top.inside.swapAt(0, 4); top.inside[1].inside = [] } completion: { told += 1 }
  w!.turn(); w!.wait(0.3); look(); w = nil
  let other = _ApxTestWindow(Text(verbatim: "other")); other.wait(0.3)
  let end = Date().addingTimeInterval(10)                     // the tasks hear of it on threads of their own
  while !left(true).isEmpty || living > 0, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)); other.turn() }
  expect(left(true), [], "left when the screen is gone"); expect(living, 0); expect(appeared, 0); expect(told, asked)
}

let lifetimeTests: [(String, () -> Void)] = [
  ("rows of another", rowsOfAnother), ("no step", noStep), ("gone before", goneBefore), ("lifted late", liftedLate), ("told within", toldWithin), ("meddling", meddling), ("asked late", askedLate), ("shut while scrolled", shutWhileScrolled),
  ("far away", farAway), ("told with the same", toldWithTheSame), ("told beside rounds", toldBesideRounds), ("larger than its place", largerThanItsPlace), ("beyond nothing", beyondNothing),
  ("coming and going", comingAndGoing),
]

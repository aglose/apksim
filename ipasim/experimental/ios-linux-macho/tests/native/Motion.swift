// What moves, a frame every 0.1 s. The screen is 40 wide: what is centred begins at (40 - its width) / 2.
import Foundation
import SwiftUI

private func near(_ a: Double, _ b: Double, _ e: Double = 0.001, _ what: String = "", line: Int = #line) { expect(abs(a - b) <= e, true, "\(what) \(a), not \(b)", line: line) }

private func near(_ a: Double, _ b: Double, _ what: String, line: Int = #line) { near(a, b, 0.001, what, line: line) }

private var last: _ApxTestWindow?
private func window<V: View>(_ v: V) -> _ApxTestWindow { last?.close(); last = _ApxTestWindow(v); return last! }

func curves() {
  // The curves of CSS with the same control points: the values are from the definition, solved with bisection apart from this code.
  near(UnitCurve.easeInOut.value(at: 0.25), 0.1292, 0.0005); near(UnitCurve.easeInOut.value(at: 0.5), 0.5)
  near(UnitCurve.linear.value(at: 0.3), 0.3); near(UnitCurve.easeIn.value(at: 0), 0); near(UnitCurve.easeOut.value(at: 1), 1)
  near(UnitCurve.easeIn.inverse.value(at: UnitCurve.easeIn.value(at: 0.4)), 0.4)
  near(UnitCurve.circularEaseIn.value(at: 0.6), 0.2)
  let s = Spring(response: 0.5, dampingRatio: 1)
  near(s.stiffness, 157.91, 0.01); near(s.damping, 25.13, 0.01); near(s.mass, 1)
  // Critically damped: 1 - (1 + wt) e^-wt
  let w = 2 * Double.pi / 0.5
  near(s.value(target: 1.0, time: 0.2), 1 - (1 + w * 0.2) * exp(-w * 0.2)); near(s.value(target: 1.0, time: 5), 1)
  let b = Spring(duration: 0.5, bounce: 0.3)
  near(b.dampingRatio, 0.7); near(b.bounce, 0.3); near(b.duration, 0.5)
  let wd = w * (1 - 0.49).squareRoot(), t = 0.15
  near(b.value(target: 1.0, time: t), 1 - exp(-0.7 * w * t) * (cos(wd * t) + 0.7 * w / wd * sin(wd * t)))
  near(b.velocity(target: 1.0, time: t), (b.value(target: 1.0, time: t + 1e-5) - b.value(target: 1.0, time: t - 1e-5)) / 2e-5, 0.01)
  expect(Animation.interactiveSpring() == Animation.interactiveSpring(response: 0.15), true)
  let pair = AnimatablePair(1.0, 2.0) + AnimatablePair(3.0, 4.0)
  expect(pair, AnimatablePair(4, 6)); near(pair.magnitudeSquared, 52)
}

private struct Moves: View {
  @State var n = 0.0
  @State var said = ""
  let animation: Animation?
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("go") { withAnimation(animation) { n += 10 } }
      Button("back") { withAnimation(animation) { n = 0 } }
      Button("jump") { n = 30 }
      Text(verbatim: "x").padding(.leading, n)
    }.frame(width: 40, alignment: .leading)
  }
}
private func x(_ w: _ApxTestWindow, _ t: String = "x") -> Double { w.screen.first { $0.hasPrefix("\(t) at ") }.flatMap { Double($0.dropFirst(t.count + 4).split(separator: ",")[0]) } ?? -1 }

func animation() {
  var w = window(Moves(animation: .linear(duration: 1)))
  near(x(w), 0); w.tap("go"); near(x(w), 0, "nothing before the first frame"); expect(w.isMoving, true)
  w.wait(0.1); near(x(w), 0); w.wait(0.3); near(x(w), 3); w.wait(0.8); near(x(w), 10); expect(w.isMoving, false)
  w.tap("go"); w.wait(0.6); near(x(w), 15); w.tap("back"); near(x(w), 15, "on from where it is"); w.wait(0.1)
  let after = x(w); expect(after > 13 && after <= 16, true, "\(after)"); w.wait(1.2); near(x(w), 0)
  w.tap("jump"); near(x(w), 30); expect(w.isMoving, false)

  w = window(Moves(animation: .linear(duration: 1).delay(0.5))); w.tap("go"); w.wait(0.6); near(x(w), 0); w.wait(0.5); near(x(w), 5)
  w = window(Moves(animation: .linear(duration: 1).speed(2))); w.tap("go"); w.wait(0.3); near(x(w), 4)
  w = window(Moves(animation: .linear(duration: 0.4).repeatCount(2, autoreverses: true))); w.tap("go"); w.wait(0.6); near(x(w), 7.5)
  w = window(Moves(animation: .linear(duration: 0.4).repeatForever(autoreverses: false))); w.tap("go"); w.wait(8.3); near(x(w), 5, 0.01); expect(w.isMoving, false, "nobody waits for it")
  w = window(Moves(animation: .spring(duration: 0.5, bounce: 0.4))); w.tap("go"); w.wait(0.5); expect(x(w) > 10, true, "beyond, and back"); w.wait(2); near(x(w), 10)
  w = window(Moves(animation: nil)); w.tap("go"); near(x(w), 10)
}

private struct Ends: View {
  @State var n = 0.0
  @State var done = 0
  var body: some View {
    VStack(spacing: 0) {
      Button("go") { withAnimation(.linear(duration: 0.5)) { n += 10 } completion: { done += 1 } }
      Button("none") { withAnimation(.linear(duration: 0.5)) {} completion: { done += 100 } }
      Text(verbatim: "x").padding(.leading, n); Text(verbatim: "done \(done)")
    }
  }
}
func completion() {
  let w = window(Ends())
  w.tap("go"); w.wait(0.4); expect(w.texts.last, "done 0"); w.wait(0.3); expect(w.texts.last, "done 1")
  w.tap("none"); w.wait(0.1); expect(w.texts.last, "done 101", "nothing to wait for")
}

private struct Shown: View, Animatable { var n: Double; var animatableData: Double { get { n } set { n = newValue } }; var body: some View { Text(verbatim: "n \(Int(n.rounded()))") } }
private struct Pad: AnimatableModifier { var n: Double; var animatableData: Double { get { n } set { n = newValue } }; func body(content: Content) -> some View { VStack(spacing: 0) { content; Text(verbatim: "m \(Int(n.rounded()))") } } }
private struct Values: View {
  @State var n = 0.0
  @State var m = 0.0
  @State var other = 0.0
  var body: some View {
    VStack(spacing: 0) {
      Button("n") { n = 10 }
      Button("m") { withAnimation(.linear(duration: 1)) { m = 10; other = 10 } }
      Shown(n: n).animation(.linear(duration: 1), value: n)
      Text(verbatim: "p").modifier(Pad(n: m))
      Shown(n: other).transaction { $0.animation = nil }
      Toggle(w: $n.animation(.linear(duration: 1)))
    }
  }
  struct Toggle: View { @Binding var w: Double; var body: some View { Button("bound") { w = 20 } } }
}
func animatedValues() {
  let w = window(Values())
  func t(_ i: Int) -> String { w.texts[i] }
  w.tap("n"); w.wait(0.5); expect(t(2), "n 4"); w.wait(0.8); expect(t(2), "n 10")
  w.tap("m"); expect(t(5), "n 10", "its transaction has no animation"); w.wait(0.6); expect(t(4), "m 5"); w.wait(0.7); expect(t(4), "m 10")
  w.tap("bound"); w.wait(0.6); expect(t(2), "n 15"); w.wait(0.6); expect(t(2), "n 20")
}

private struct Comes: View {
  @State var on = false
  let how: AnyTransition
  var body: some View { VStack(spacing: 0) { Button("go") { withAnimation(.linear(duration: 1)) { on.toggle() } }; if on { Text(verbatim: "x").frame(width: 10, height: 10).transition(how) }; Text(verbatim: "end") } }
}
private struct Bare: View {
  @State var on = false
  let how: AnyTransition
  var body: some View { VStack(spacing: 0) { Button("go") { on.toggle() }; if on { Text(verbatim: "x").frame(width: 10, height: 10).transition(how) }; Text(verbatim: "end") } }
}
private struct Turned: Transition { func body(content: Content, phase: TransitionPhase) -> some View { content.padding(.leading, phase.isIdentity ? 0 : phase == .willAppear ? 20 : 10) } }
func transitions() {
  var w = window(Comes(how: .move(edge: .leading)))
  w.tap("go"); w.wait(0.6)
  near(x(w), 19.5 - 5, 0.01, "half of its width away"); expect(w.texts.contains("x"), true); w.wait(0.7); near(x(w), 19.5)
  w.tap("go"); expect(w.texts.contains("x"), true, "it leaves"); w.wait(0.6); near(x(w), 14.5, 0.01); w.wait(0.6); expect(w.texts, ["go", "end"])
  w.tap("go"); w.wait(0.3); w.tap("go"); w.tap("go"); w.wait(3); expect(w.texts, ["go", "x", "end"], "back while it leaves")
  w = window(Comes(how: .asymmetric(insertion: .identity, removal: .opacity)))
  w.tap("go"); near(x(w), 19.5); w.wait(1.2); w.tap("go"); w.wait(0.6); expect(w.texts.contains("x"), true); w.wait(0.6); expect(w.texts, ["go", "end"])
  w = window(Comes(how: AnyTransition(Turned())))
  w.tap("go"); w.wait(0.1); let first = x(w); w.wait(1.2); let end = x(w); near(first, 29.5); near(end, 19.5)
  w.tap("go"); w.wait(0.6); near(x(w), 24.5, 0.01, "goes on by itself"); w.wait(0.7); expect(w.texts, ["go", "end"])
  // A transition with an animation of its own needs no other, also as one of the two sides.
  w = window(Bare(how: .asymmetric(insertion: .move(edge: .leading).animation(.linear(duration: 1)), removal: .opacity.animation(.linear(duration: 1)))))
  w.tap("go"); w.wait(0.6); near(x(w), 14.5, 0.01, "comes by its own animation"); w.wait(0.7); near(x(w), 19.5)
  w.tap("go"); w.wait(0.6); expect(w.texts.contains("x"), true, "leaves by its own"); w.wait(0.7); expect(w.texts, ["go", "end"])
}

private struct Match: View {
  @Namespace var space
  @State var right = false
  var body: some View {
    VStack(spacing: 0) {
      Button("go") { withAnimation(.linear(duration: 1)) { right.toggle() } }
      HStack(spacing: 0) {
        if !right { Text(verbatim: "a").matchedGeometryEffect(id: 1, in: space).frame(width: 10, alignment: .leading) }
        Spacer(minLength: 0)
        if right { Text(verbatim: "b").matchedGeometryEffect(id: 1, in: space).frame(width: 10, alignment: .trailing) }
      }
    }
  }
}
func matched() {
  let w = window(Match())
  near(x(w, "a"), 0); w.tap("go"); w.wait(0.1); near(x(w, "b"), 0, 0.01, "from the place of the other"); w.wait(0.5); near(x(w, "b"), 19.5, 0.1); w.wait(0.6); near(x(w, "b"), 39)
  expect(w.texts, ["go", "b"])
  let v = window(Later())
  func b() -> Double { x(v, "b") }
  v.tap("a"); v.wait(1.2); expect(v.texts, ["a", "b", "both", "other", "#"]); for _ in 0 ..< 8 { v.tap("other") }; v.tap("b"); v.wait(0.1); near(b(), 29.5, 0.01, "long after the other one left it comes at its own place"); v.wait(1.2); near(b(), 29.5)
  v.tap("b"); v.wait(1.2); v.tap("a"); v.wait(1.2); v.tap("both"); v.wait(0.6); near(b(), 14.75, 0.1, "in the change in which the other one leaves it takes its place"); v.wait(0.6); near(b(), 29.5)
}
/// Two of one name, the first of which can be gone before the second one comes.
private struct Later: View {
  @Namespace var space
  @State var a = true
  @State var b = false
  @State var c = 0                                            // others, one of which may get the memory of the first
  func move(_ f: @escaping () -> Void) -> () -> Void { { withAnimation(.linear(duration: 1), f) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("a", action: move { a.toggle() }); Button("b", action: move { b.toggle() }); Button("both", action: move { a.toggle(); b.toggle() })
      Button("other") { c += 1 }
      ZStack(alignment: .topLeading) {
        Color.clear
        ForEach(0 ..< c, id: \.self) { i in Text(verbatim: "").matchedGeometryEffect(id: "c\(i)", in: space) }
        if a { Text(verbatim: "a").matchedGeometryEffect(id: 1, in: space) }
        if b { Text(verbatim: "b").matchedGeometryEffect(id: 1, in: space).padding(.leading, 29.5) }
      }
    }
  }
}

private struct Phased: View {
  @State var n = 0
  var body: some View {
    VStack(spacing: 0) {
      Button("go") { n += 1 }
      PhaseAnimator([0.0, 10.0, 5.0], trigger: n) { Shown(n: $0) } animation: { _ in .linear(duration: 0.5) }
    }
  }
}
func phases() {
  let w = window(Phased())
  expect(w.texts, ["go", "n 0"]); w.wait(1); expect(w.texts, ["go", "n 0"], "waits for the trigger")
  w.tap("go"); var seen: [Int] = []
  for _ in 0 ..< 25 { w.wait(0.1); let v = Int(w.texts[1].dropFirst(2))!; if seen.last != v { seen.append(v) } }
  expect(seen.max(), 10); expect(seen.last, 0, "back at the first \(seen)"); expect(w.isMoving, false)
}
private struct Keyed: View {
  @State var n = 0
  struct V { var a = 0.0, b = 0.0 }
  var body: some View {
    VStack(spacing: 0) {
      Button("go") { n += 1 }
      KeyframeAnimator(initialValue: V(), trigger: n) { v in Text(verbatim: "\(Int(v.a.rounded())) \(Int(v.b.rounded()))") } keyframes: { _ in
        KeyframeTrack(\.a) { LinearKeyframe(10, duration: 0.5); LinearKeyframe(0, duration: 0.5) }
        KeyframeTrack(\.b) { MoveKeyframe(7); CubicKeyframe(3, duration: 0.4) }
      }
    }
  }
}
func keyframes() {
  let w = window(Keyed())
  expect(w.texts[1], "0 0"); w.tap("go"); w.wait(0.1); expect(w.texts[1], "0 7"); w.wait(0.5); expect(w.texts[1], "10 3"); w.wait(0.2); expect(w.texts[1], "6 3")
  let line = KeyframeTimeline(initialValue: 0.0) { LinearKeyframe(4.0, duration: 1); LinearKeyframe(0.0, duration: 1) }
  near(line.duration, 2); near(line.value(time: 0.5), 2); near(line.value(progress: 0.75), 2)
}

// From right to left: what an app names by a point of a view, and what the views of the kit are told. The screen is 40 wide.
import Foundation
import SwiftUI

private func word(_ s: String) -> Text { Text(verbatim: s) }
private extension View { func turned(_ on: Bool = true) -> some View { environment(\.layoutDirection, on ? .rightToLeft : .leftToRight) } }
private func place(_ w: _ApxTestWindow, _ t: String) -> String { w.screen.first { $0.hasPrefix(t + " at ") }.map { String($0.dropFirst(t.count + 4)) } ?? "nowhere" }

/// UnitPoint: "In a right-to-left environment, the origin moves to the upper-right corner".
private func gradients() {
  var e = EnvironmentValues()
  func said(_ k: _ApxGradient.Kind) -> String {
    switch k._apxSeen(e) {
    case .linear(let a, let b): "\(a.x),\(a.y) \(b.x),\(b.y)"
    case .radial(let c, let a, let b), .elliptical(let c, let a, let b): "\(c.x),\(c.y) \(a) \(b)"
    case .angular(let c, let a, let b): "\(c.x),\(c.y) \(Int(a * 180 / .pi)) \(Int(b * 180 / .pi))"
    }
  }
  expect(said(.linear(from: .leading, to: .bottomTrailing)), "0.0,0.5 1.0,1.0")
  e.layoutDirection = .rightToLeft
  expect(said(.linear(from: .leading, to: .bottomTrailing)), "1.0,0.5 0.0,1.0")
  expect(said(.radial(center: .topLeading, from: 1, to: 9)), "1.0,0.0 1.0 9.0"); expect(said(.elliptical(center: .trailing, from: 0, to: 1)), "0.0,0.5 0.0 1.0")
  expect(said(.angular(center: .center, from: 0, to: .pi / 2)), "0.5,0.5 180 90", "from the x axis, which points to the left")
}

private struct Grows: View {
  @State var on = false
  var body: some View { VStack(spacing: 0) { Button("go") { withAnimation(.linear(duration: 1)) { on.toggle() } }; if on { word("x").transition(.scale(scale: 0.5, anchor: .topLeading)) } } }
}
private struct Matches: View {
  @Namespace var space
  @State var on = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("go") { on = true }
      word("abcdefgh").matchedGeometryEffect(id: 1, in: space)
      word("a").matchedGeometryEffect(id: 1, in: space, properties: .position, anchor: .leading, isSource: false)
    }
  }
}
private func points() {
  for rtl in [false, true] {
    var w = _ApxTestWindow(Grows().turned(rtl)); w.tap("go"); w.wait(0.5)
    expect(w.anchors, [UnitPoint(x: rtl ? 1 : 0, y: 0)], "a transition grows from the corner where the text begins"); w.close()
    w = _ApxTestWindow(Matches().turned(rtl))
    let long = Double(place(w, "abcdefgh").split(separator: ",")[0])!, short = Double(place(w, "a").split(separator: ",")[0])!
    expect(short, rtl ? long + 7 : long, "at the leading end of the other"); w.close()
  }
}

private struct Columns: View {
  let anchor: UnitPoint?
  @State var n = 100
  var body: some View {
    ScrollViewReader { p in
      VStack(spacing: 0) {
        Button("lead") { p.scrollTo(50, anchor: .leading) }; Button("trail") { p.scrollTo(50, anchor: .trailing) }; Button("more") { n += 100 }
        ScrollView(.horizontal) { LazyHStack(spacing: 0) { ForEach(0 ..< n, id: \.self) { word("k\($0)").frame(width: 10) } } }.defaultScrollAnchor(anchor)
      }
    }
  }
}
private func scrollAnchors() {
  func at(_ w: _ApxTestWindow, _ t: String) -> Double { Double(place(w, t).split(separator: ",").first ?? "") ?? -1000 }
  for rtl in [false, true] {
    func seen(_ w: _ApxTestWindow, _ i: Int) -> Bool { w.texts.contains("k\(i)") }
    var w = _ApxTestWindow(Columns(anchor: nil).turned(rtl))
    // Four of them fit, and one more is made at each side at most.
    w.tap("lead"); expect([seen(w, 47), seen(w, 50), seen(w, 53)], [false, true, true], "it stands where a line begins"); w.tap("trail"); expect([seen(w, 47), seen(w, 50), seen(w, 53)], [true, true, false], "and where one ends")
    w = _ApxTestWindow(Columns(anchor: .leading).turned(rtl)); expect([seen(w, 0), seen(w, 99)], [true, false], "begins at its beginning")
    w = _ApxTestWindow(Columns(anchor: .trailing).turned(rtl)); expect([seen(w, 0), seen(w, 99)], [false, true], "begins at its end")
    w.tap("more"); expect([seen(w, 99), seen(w, 199)], [false, true], "and stays there")
  }
}

/// A slider or a switch has no other way to know where the text around it begins.
private struct Turns: View {
  @State var on = false
  @State var more = false
  var body: some View {
    VStack(spacing: 0) {
      Button("go") { on.toggle() }; Button("more") { more = true }
      VStack(spacing: 0) { word("in"); word("back").turned(false); if more { word("late") } }.turned(on)
    }
  }
}
private func directions() {
  let w = _ApxTestWindow(Turns())
  expect(w.directions, ["go left", "more left", "in left", "back left"])
  w.tap("go"); expect(w.directions, ["go left", "more left", "in right", "back left"], "at run time")
  w.tap("more"); expect(w.directions, ["go left", "more left", "in right", "back left", "late right"], "also what comes later")
  w.tap("go"); expect(w.directions, ["go left", "more left", "in left", "back left", "late left"])
  var e = EnvironmentValues(); w.set(Turns(), e); e.layoutDirection = .rightToLeft; w.set(Turns(), e)
  expect(w.directions.prefix(2), ["go right", "more right"], "all of a window")
}

/// The frames of a proxy, `offset` and `position` are of one space, whose origin is the upper left corner of the reader: what an app puts at a frame is there.
private struct Marks: PreferenceKey {
  static var defaultValue: [Anchor<CGRect>] { [] }
  static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}
private func frames() {
  for rtl in [false, true] {
    func seen<V: View>(_ what: String, line: Int = #line, @ViewBuilder _ mark: @escaping (CGRect) -> V) {
      let w = _ApxTestWindow(HStack(spacing: 3) { word("abc"); word("de").anchorPreference(key: Marks.self, value: .bounds) { [$0] }; word("f") }.frame(width: 40, alignment: .leading)
        .overlayPreferenceValue(Marks.self) { a in GeometryReader { g in ForEach(a.indices, id: \.self) { mark(g[a[$0]]) } } }.turned(rtl))
      expect(place(w, "<>"), place(w, "de"), "\(what), \(rtl ? "right to left" : "left to right")", line: line)
    }
    seen("offset") { word("<>").offset(x: $0.minX, y: $0.minY) }
    seen("a frame and offset") { word("<>").frame(width: $0.width, height: $0.height).offset(x: $0.minX, y: $0.minY) }
    seen("position") { word("<>").position(x: $0.midX, y: $0.midY) }
    // What stands in a reader is laid out in the direction of the text all the same.
    let w = _ApxTestWindow(GeometryReader { g in HStack(spacing: 0) { word("a"); Spacer(); word("b") }.frame(width: g.size.width) }.turned(rtl))
    expect([place(w, "a"), place(w, "b")], rtl ? ["39,0", "0,0"] : ["0,0", "39,0"])
  }
}

private func digits() {
  expect(_apxDigits(7, 2, Locale(identifier: "en_US")), "07"); expect(_apxDigits(2025, 1, Locale(identifier: "de_DE")), "2025")
  expect(_apxDigits(28, 1, Locale(identifier: "ar_EG")), "٢٨", "a day in the digits of the locale")
}

let directionTests: [(String, () -> Void)] = [("gradients from the right", gradients), ("anchors from the right", points), ("scroll anchors from the right", scrollAnchors), ("directions", directions), ("frames from the right", frames),
  ("digits", digits)]

// Layout, natively: every place here was worked out by hand. A letter is 1 by 1, the screen 40 by 100, a colour is a "#".
import Foundation
import SwiftUI

private func word(_ s: String) -> Text { Text(verbatim: s) }
private func screen(_ v: some View, _ change: (inout EnvironmentValues) -> Void = { _ in }) -> [String] { var e = EnvironmentValues(); change(&e); return _ApxTestWindow(v, e).screen }
/// In the corner of the screen, so that places are easy to say.
private func corner(_ v: some View) -> some View { v.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }

func layers() {
  expect(screen(corner(word("abcdef").frame(width: 10, height: 4).background { word("b") })), ["b at 4.5,1.5", "abcdef at 2,1.5"], "behind comes first")
  expect(screen(corner(word("abcdef").frame(width: 10, height: 4).overlay(alignment: .bottomTrailing) { word("o") })), ["abcdef at 2,1.5", "o at 9,3"])
  expect(screen(corner(word("ab").padding(1).background(Color.red))), ["# at 0,0", "ab at 1,1"])
  expect(screen(corner(HStack(spacing: 0) { Group { word("ab"); word("c") }.overlay(word("x"), alignment: .topLeading) })), ["ab at 0,0", "x at 0,0", "c at 2,0", "x at 2,0"], "one for each view")
  expect(screen(corner(word("abcd").overlay(alignment: .leading) { word("x"); word("yz") })), ["abcd at 0,0", "x at 0,0", "yz at 0,0"], "several lie on top of each other")
  expect(screen(corner(word("abcd").overlay(alignment: .leading) { word("x") }.environment(\.layoutDirection, .rightToLeft))), ["abcd at 0,0", "x at 3,0"])
  let w = _ApxTestWindow(Over())
  expect(w.texts, ["n0", "yes"]); w.tap("n0"); expect(w.texts, ["n1"]); w.tap("n1"); expect(w.texts, ["n2", "yes"])
}
private struct Over: View { @State var n = 0; var body: some View { Button { n += 1 } label: { word("n\(n)") }.overlay { if n % 2 == 0 { word("yes") } } } }

func placing() {
  expect(screen(corner(HStack(spacing: 0) { word("a").offset(x: 3, y: 2); word("b") })), ["a at 3,2", "b at 1,0"])
  expect(screen(word("abcd").position(x: 10, y: 20)), ["abcd at 8,19.5"])
  expect(screen(corner(word("abcdef").fixedSize().frame(width: 2, alignment: .leading))), ["abcdef at 0,0"])
  expect(screen(corner(VStack(spacing: 0) { word("abcdef").frame(width: 2); word("x") })).last, "x at 0.5,3")
  expect(screen(corner(VStack(alignment: .leading, spacing: 0) { Color.red.aspectRatio(2, contentMode: .fit).frame(width: 20, height: 30); word("x") })), ["# at 0,10", "x at 0,30"], "20 by 10 in the middle")
  expect(screen(corner(ZStack(alignment: .topLeading) { Color.red.aspectRatio(2, contentMode: .fill).frame(width: 20, height: 30) })), ["# at -20,0"], "60 by 30")
  expect(screen(corner(HStack(spacing: 0) { Color.red.containerRelativeFrame(.horizontal, count: 4, span: 1, spacing: 0); word("x") }.frame(height: 10))), ["# at 0,0", "x at 10,4.5"])
  expect(screen(corner(HStack(spacing: 0) { Color.red.containerRelativeFrame(.horizontal) { w, _ in w / 2 }; word("x") }.frame(height: 10))).last, "x at 20,4.5")
  expect(screen(corner(VStack(spacing: 0) { word("a"); Divider(); word("b") }.frame(width: 10))), ["a at 4.5,0", "- at 0,1", "b at 4.5,2"])
  expect(screen(corner(HStack(spacing: 0) { word("a"); Divider(); word("b") }.frame(height: 9))), ["a at 0,4", "- at 1,0", "b at 2,4"])
}

private enum Mine: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { 0 } }
extension HorizontalAlignment { fileprivate static let mine = HorizontalAlignment(Mine.self) }
extension VerticalAlignment { fileprivate static let mine = VerticalAlignment(Mine.self) }
func guides() {
  expect(screen(corner(VStack(alignment: .leading, spacing: 0) { word("abcd"); word("xy").alignmentGuide(.leading) { _ in -3 } })), ["abcd at 0,0", "xy at 3,1"])
  expect(screen(corner(VStack(alignment: .leading, spacing: 0) { word("abcd"); word("xy").alignmentGuide(.leading) { $0[.trailing] } })), ["abcd at 0,0", "xy at -2,1"], "the frame has the common line of the stack at its edge")
  expect(screen(corner(VStack(alignment: .mine, spacing: 0) { word("abcd").alignmentGuide(HorizontalAlignment.mine) { $0.width }; word("xy") })), ["abcd at 0,0", "xy at 4,1"])
  // Across stacks: b, the second line of the left stack, beside c.
  expect(screen(corner(HStack(alignment: .mine, spacing: 0) {
    VStack(spacing: 0) { word("a"); word("b").alignmentGuide(VerticalAlignment.mine) { _ in 0 } }
    word("c").alignmentGuide(VerticalAlignment.mine) { _ in 0 }
  })), ["a at 0,0", "b at 0,1", "c at 1,1"])
  expect(screen(corner(HStack(alignment: .mine, spacing: 0) {
    VStack(spacing: 0) { word("a"); word("b").alignmentGuide(VerticalAlignment.mine) { _ in 0 }.padding(.top, 2) }
    word("c")
  })), ["a at 0,0", "b at 0,3", "c at 1,3"], "through the padding")
  expect(screen(corner(ZStack(alignment: .topLeading) { Color.red.frame(width: 9, height: 9); word("x").alignmentGuide(.leading) { _ in -2 }.alignmentGuide(.top) { _ in -3 } })), ["# at 0,0", "x at 2,3"])
}

private struct Reads: View {
  @State var n = 0
  var body: some View {
    VStack(spacing: 0) {
      Button { n += 1 } label: { word("n\(n)") }
      GeometryReader { p in
        word("\(Int(p.size.width))x\(Int(p.size.height))"); word("n\(n)").offset(y: 1)
        word("\(Int(p.frame(in: .global).minY)) \(Int(p.frame(in: .named("s")).minX)) \(Int(p.frame(in: .local).minX))").offset(y: 2)
      }.frame(width: 30, height: 10)
      Color.red.frame(height: CGFloat(n))
    }
    .padding(.leading, 5).coordinateSpace(name: "s")
  }
}
private struct Sizes: PreferenceKey { static let defaultValue: [String: CGFloat] = [:]; static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { $1 } } }
private struct Measures: View {
  @State var words = ["abc", "de", "f"]
  @State var widths: [String: CGFloat] = [:]
  @State var moved: [CGFloat] = []
  var body: some View {
    VStack(spacing: 0) {
      ForEach(words, id: \.self) { w in word(w).background(GeometryReader { Color.clear.preference(key: Sizes.self, value: [w: $0.size.width]) }) }
      word(widths.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" }.joined(separator: " "))
      Button { words.removeLast() } label: { word("less") }.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { moved.append($0) }
      word("moved \(moved.count)")
    }.onPreferenceChange(Sizes.self) { widths = $0 }
  }
}
private struct Marked: PreferenceKey { static let defaultValue: Anchor<CGRect>? = nil; static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() } }
private struct Marks: View {
  @State var one = 1
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(0 ..< 3) { i in Button { one = i } label: { word("row\(i)") }.anchorPreference(key: Marked.self, value: .bounds) { i == one ? $0 : nil } }
    }.overlayPreferenceValue(Marked.self) { a in GeometryReader { p in if let a { word("<").offset(x: p[a].maxX, y: p[a].minY) } } }
  }
}
func geometry() {
  let w = _ApxTestWindow(corner(Reads()))
  expect(w.screen, ["[n0] at 21.5,0", "30x10 at 7.5,1", "n0 at 7.5,2", "1 7 0 at 7.5,3", "# at 5,11"])
  w.tap("n0"); expect(w.texts, ["n1", "30x10", "n1", "1 7 0", "#"])
  w.set(corner(Reads().padding(.top, 7))); expect(w.screen[3], "8 7 0 at 7.5,10", "another view: a new one")
  let c = _ApxTestWindow(Reads())
  expect(c.texts[3], "45 7 0"); c.tap("n0"); expect(c.texts[3], "45 7 0"); c.tap("n1"); expect(c.texts[3], "44 7 0", "it moved, and has its old size")
}
func measures() {
  let m = _ApxTestWindow(Measures())
  expect(m.texts.filter { $0 != "#" }, ["abc", "de", "f", "abc=3 de=2 f=1", "less", "moved 1"])
  m.tap("less"); expect(m.texts.filter { $0 != "#" }, ["abc", "de", "abc=3 de=2", "less", "moved 2"])
}
func anchors() {
  let w = _ApxTestWindow(corner(Marks()))
  expect(w.screen, ["[row0] at 0,0", "[row1] at 0,1", "[row2] at 0,2", "< at 4,1"])
  w.tap("row2"); expect(w.screen.last, "< at 4,2")
}

private struct Turns: View {
  @State var wide = false
  var body: some View {
    let l = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    l { Tapped(); Spacer(); Button { wide.toggle() } label: { word("turn") } }
  }
}
private struct Tapped: View { @State var n = 0; var body: some View { Button { n += 1 } label: { word("t\(n)") } } }
func fitting() {
  func fits(_ width: CGFloat) -> [String] { _ApxTestWindow(ViewThatFits { word("a long one"); word("short").onAppear { log.append("short") }; word("s").onAppear { log.append("s") } }.frame(width: width)).texts }
  expect(fits(10), ["a long one"]); expect(said(), [])
  expect(fits(9), ["short"]); expect(said(), ["short"]); expect(fits(1), ["s"]); expect(said(), ["s"])
  expect(_ApxTestWindow(ViewThatFits(in: .vertical) { word("abcdef"); word("gh") }.frame(width: 2, height: 2)).texts, ["gh"])
  let w = _ApxTestWindow(Turns())
  expect(w.screen, ["[t0] at 19,0", "[turn] at 18,99"]); w.tap("t0"); w.tap("turn")
  expect(w.screen, ["[t1] at 0,49.5", "[turn] at 36,49.5"], "the same views in another layout")
}

func safeArea() {
  func safe(_ v: some View) -> [String] { let w = _ApxTestWindow(v); w.insets = EdgeInsets(top: 10, leading: 0, bottom: 5, trailing: 0); w.turn(); return w.screen }
  func frames(_ v: some View) -> [String] { safe(v.coordinateSpace(name: "all")) }
  func said(_ p: GeometryProxy) -> Text { let f = p.frame(in: .global), i = p.safeAreaInsets; return word("\(Int(f.minY)) \(Int(f.maxY)) i\(Int(i.top)) \(Int(i.bottom))") }
  expect(frames(GeometryReader { said($0) }), ["10 95 i10 5 at 0,10"])
  expect(frames(GeometryReader { said($0) }.ignoresSafeArea()), ["0 100 i10 5 at 0,0"])
  expect(frames(GeometryReader { said($0) }.ignoresSafeArea(edges: .top)), ["0 95 i10 5 at 0,0"])
  expect(frames(GeometryReader { said($0) }.ignoresSafeArea(.keyboard)), ["10 95 i10 5 at 0,10"])
  expect(frames(GeometryReader { said($0) }.padding(1).ignoresSafeArea()), ["1 99 i10 5 at 1,1"], "it reaches into the unsafe part")
  expect(frames(GeometryReader { said($0) }.frame(height: 20).ignoresSafeArea()), ["42 62 i0 0 at 0,42.5"], "it touches neither edge")
  expect(frames(VStack(spacing: 0) { word("a"); Spacer() }.background { Color.red.ignoresSafeArea() }), ["# at 19.5,0", "a at 19.5,10"], "a background goes under the bars")
  let bar = GeometryReader { said($0) }.safeAreaInset(edge: .bottom, spacing: 0) { word("bar") }
  expect(frames(bar), ["10 94 i10 6 at 0,10", "bar at 18.5,94"])
  expect(frames(GeometryReader { said($0) }.ignoresSafeArea().safeAreaInset(edge: .bottom, spacing: 0) { word("bar") }), ["0 100 i10 6 at 0,0", "bar at 18.5,94"])
  expect(frames(GeometryReader { said($0) }.safeAreaPadding(.top, 4)), ["14 95 i14 5 at 0,14"])
  expect(frames(VStack(spacing: 0) { word("a"); GeometryReader { said($0) }.ignoresSafeArea().safeAreaInset(edge: .bottom, spacing: 0) { word("bar") } }), ["a at 19.5,10", "11 100 i0 6 at 0,11", "bar at 18.5,94"], "not over what is above it")
  expect(frames(GeometryReader { said($0) }.ignoresSafeArea().safeAreaInset(edge: .bottom, spacing: 0) { word("bar") }.frame(height: 20)), ["42 62 i0 1 at 0,42.5", "bar at 18.5,61.5"], "in the middle of the screen: under the bar, and no further")
}

func grids() {
  expect(screen(corner(Grid(horizontalSpacing: 1, verticalSpacing: 0) {
    GridRow { word("a"); word("bbbb") }
    GridRow { word("ccc"); word("d") }
  })), ["a at 1,0", "bbbb at 4,0", "ccc at 0,1", "d at 5.5,1"])
  expect(screen(corner(Grid(alignment: .topLeading, horizontalSpacing: 1, verticalSpacing: 0) {
    GridRow { word("a"); word("bbbb").gridColumnAlignment(.trailing); word("e").frame(height: 3) }
    GridRow(alignment: .bottom) { word("ccc"); word("d") }
    Divider().gridCellUnsizedAxes(.horizontal)
    GridRow { word("wide").gridCellColumns(2); word("z") }
    GridRow { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); word("y").gridCellAnchor(.trailing) }
  })), ["a at 0,0", "bbbb at 4,0", "e at 9,1", "ccc at 0,3", "d at 7,3", "- at 0,4", "wide at 0,5", "z at 9,5", "# at 0,6", "y at 7,6"])
  expect(screen(corner(Grid(horizontalSpacing: 0, verticalSpacing: 0) { GridRow { word("ab"); Color.red }; GridRow { word("c"); word("d") } })), ["ab at 0,49", "# at 2,0", "c at 0.5,99", "d at 20.5,99"], "a colour takes what is left")
  expect(screen(corner(HStack(spacing: 0) { GridRow { word("a"); word("b") } })), ["a at 0,0", "b at 1,0"], "a row without a grid is a group")
  // From right to left all but the places is the same: they are those above, seen in a mirror of 40.
  struct Turning: View {
    @State var turned = false
    var body: some View {
      VStack(spacing: 0) {
        Button("turn") { turned.toggle() }
        Grid(alignment: .topLeading, horizontalSpacing: 1, verticalSpacing: 0) {
          GridRow { word("a"); word("bbbb").gridColumnAlignment(.trailing) }
          GridRow { word("ccc"); word("d") }
          GridRow { word("wide").gridCellColumns(2) }
          GridRow { word("y").gridCellAnchor(.trailing) }
        }.frame(width: 40, alignment: .leading)
      }.environment(\.layoutDirection, turned ? .rightToLeft : .leftToRight)
    }
  }
  let w = _ApxTestWindow(Turning()); func x() -> [String] { w.screen.dropFirst().map { String($0.split(separator: ",")[0]) } }
  expect(x(), ["a at 0", "bbbb at 4", "ccc at 0", "d at 7", "wide at 0", "y at 2"])
  w.tap("turn"); expect(x(), ["a at 39", "bbbb at 32", "ccc at 37", "d at 32", "wide at 36", "y at 37"], "from right to left")
  // An app's layout may keep its subviews too.
  struct Keeps: Layout {
    func makeCache(subviews: Subviews) -> [LayoutSubview] { Array(subviews) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [LayoutSubview]) -> CGSize { CGSize(width: 10, height: 1) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [LayoutSubview]) { for (i, v) in cache.enumerated() { v.place(at: CGPoint(x: b.minX + CGFloat(i), y: b.minY), proposal: .unspecified) } }
  }
  expect(screen(Keeps { word("a"); word("b") }.frame(width: 40, alignment: .leading).environment(\.layoutDirection, .rightToLeft)).map { String($0.split(separator: ",")[0]) }, ["a at 39", "b at 38"])
}

/// What changes its size while the grid is being laid out: the text in it knows only then how wide its scroll view is.
func gridsInMotion() {
  let w = _ApxTestWindow(corner(Grid(horizontalSpacing: 0, verticalSpacing: 0) {
    GridRow { ScrollView(.horizontal) { word("abcdefghijklmnopqrst").containerRelativeFrame(.horizontal) } }
    GridRow { word("below") }
  }))
  func below() -> String { w.screen.first { $0.hasPrefix("below") }.map { String($0.split(separator: ",")[1]) } ?? "nowhere" }
  expect(below(), "1")
  w.size = CGSize(width: 10, height: 100); w.turn(); expect(below(), "2", "two lines now")
  w.size = CGSize(width: 5, height: 100); w.turn(); expect(below(), "4")
  w.size = CGSize(width: 40, height: 100); w.turn(); expect(below(), "1")
}
/// A part of a container that is only as large as its content.
private struct Shares: View {
  let axes: Axis.Set, share: AnyView
  @State var n = 0
  var body: some View { VStack(spacing: 0) { Button { n += 1 } label: { word("again") }; ScrollView(axes) { VStack(spacing: 0) { share; word("\(n)") } } } }
}
func sharesOfContainers() {
  _apxGaps = []
  func sizes(_ axes: Axis.Set, _ v: some View) -> [String] {
    var seen: [String] = []
    let w = _ApxTestWindow(Shares(axes: axes, share: AnyView(v.onGeometryChange(for: CGSize.self) { $0.size } action: { seen.append("\(Int($0.width))x\(Int($0.height))") })))
    for _ in 0 ..< 3 { w.tap("again"); w.drag(1) }
    let was = seen
    w.size.width = 20; w.size.height = 51; w.turn(); w.tap("again")
    return was + ["|"] + seen.dropFirst(was.count)
  }
  expect(sizes(.vertical, Color.red.frame(height: 5).containerRelativeFrame(.horizontal) { w, _ in w / 2 }), ["20x5", "|", "10x5"], "half of what the scroll view was offered")
  expect(sizes(.vertical, Color.red.frame(height: 5).containerRelativeFrame(.horizontal, count: 4, span: 1, spacing: 0)), ["10x5", "|", "5x5"])
  expect(sizes(.horizontal, Color.red.frame(width: 5).containerRelativeFrame(.vertical) { h, _ in h / 9 }), ["5x11", "|", "5x5"], "the other way")
  let wide = Color.red.frame(height: 5).containerRelativeFrame(.horizontal) { w, _ in w / 2 }
  var parts: [Int] = []
  let narrow = _ApxTestWindow(ScrollView { VStack(spacing: 0) { Color.blue.frame(width: 60, height: 1); wide.onGeometryChange(for: Int.self) { Int($0.size.width) } action: { parts.append($0) } } }.frame(width: 16))
  for _ in 0 ..< 3 { narrow.drag(1) }
  expect(parts, [8], "beside something that is wider than the room")
  expect(_apxGaps, [], "no layout without an end")
  let w = _ApxTestWindow(ScrollView { word("ab").containerRelativeFrame(.horizontal) { w, _ in w / 2 } }.fixedSize(horizontal: true, vertical: false))
  let was = w.screen; for _ in 0 ..< 3 { w.drag(1) }; expect(w.screen, was, "and where nothing is offered")
}

/// A scroll view of 10 lines, as Lists/ has them.
private struct Scrolls: View {
  @State var top = 0
  var body: some View {
    VStack(spacing: 0) {
      word("top \(top)")
      _ApxTestScroll(height: 10) {
        word("a").containerRelativeFrame(.vertical).onGeometryChange(for: Int.self) { Int($0.frame(in: .global).minY) } action: { top = $0 }
        GeometryReader { p in word("\(Int(p.frame(in: .scrollView).minY)) i\(Int(p.safeAreaInsets.top))") }.frame(height: 90)
      }
    }
  }
}
func scrolling() {
  let w = _ApxTestWindow(Scrolls())
  w.insets = EdgeInsets(top: 9, leading: 0, bottom: 0, trailing: 0); w.turn()
  expect(w.screen, ["top 50 at 17,49", "a at 19.5,54.5", "10 i0 at 0,60"])
  _ApxTestScroller.last!.scroll(to: 4); w.turn()
  expect(w.texts, ["top 46", "a", "6 i0"])
}

private struct ThousandPlaced: View {
  @State var rows = Array(0 ..< 1000)
  @State var changed = 0
  var body: some View { VStack(spacing: 0) { Button { changed += 1 } label: { word("change") }; ForEach(rows, id: \.self) { Numbered(n: $0, mark: $0 == 500 ? changed : 0) } } }
}
nonisolated(unsafe) private var numbered = 0
private struct Numbered: View { let n: Int, mark: Int; var body: some View { let _ = numbered += 1; HStack(spacing: 1) { word("\(n)"); word("\(mark)") } } }
/// One of a thousand rows changes: only that one is made, measured and drawn again.
func thousand() {
  let w = _ApxTestWindow(ThousandPlaced())
  expect(numbered, 1000); numbered = 0
  let t = Date(); w.tap("change")
  expect(numbered, 1); expect(measured <= 3, true, "one text, by three proposals"); expect(framesSet, 0); expect(synced, 0)
  expect(Date().timeIntervalSince(t) < 0.5, true, "\(Date().timeIntervalSince(t)) s")
}

let layoutTests: [(String, () -> Void)] = [
  ("layers", layers), ("subviews", subviews), ("placing", placing), ("guides", guides), ("geometry", geometry), ("measures", measures), ("anchors", anchors), ("fitting", fitting), ("safe area", safeArea), ("grids", grids),
  ("grids in motion", gridsInMotion), ("shares of containers", sharesOfContainers),
  ("scrolling", scrolling), ("thousand rows", thousand),
]

private struct NoteKey: ContainerValueKey { static var defaultValue: Int { 0 } }
extension ContainerValues { fileprivate var note: Int { get { self[NoteKey.self] } set { self[NoteKey.self] = newValue } } }
private struct Pieces: View {
  @State var n = 1
  var body: some View {
    VStack(spacing: 0) {
      Button { n += 1 } label: { word("n\(n)") }
      Group(subviews: Group { word("a").containerValue(\.note, 3); ForEach(0..<n, id: \.self) { word("f\($0)") } }) { all in
        word("\(all.count) \(all[0].containerValues.note) \(all[1].containerValues.note)")
        all.last
        all.prefix(1)
      }
      ForEach(subviews: Group { word("x"); word("y").tag(7) }) { s in HStack(spacing: 0) { word("-"); s; if s.containerValues.hasTag(7) { word("t") } } }
    }
  }
}
private struct Parts: View {
  var body: some View {
    VStack(spacing: 0) {
      Group(sections: Group { word("a"); word("b"); Section("h") { word("c") }; word("d") }) { all in word("\(all.count)"); all[0].content; all[1].header; all[1].content; all[2].content }
      ForEach(sections: Group { Section("i") { word("e"); word("f") } }) { s in s.header; word("\(s.content.count)") }
    }
  }
}
func subviews() {
  let w = _ApxTestWindow(Pieces())
  expect(w.texts, ["n1", "2 3 0", "f0", "a", "-", "x", "-", "y", "t"])
  w.tap("n1"); expect(w.texts, ["n2", "3 3 0", "f1", "a", "-", "x", "-", "y", "t"], "one more view in the content")
  expect(_ApxTestWindow(Parts()).texts, ["3", "a", "b", "h", "c", "d", "i", "2"])
}

// The view: the plot with its marks, the axes around it, the legend, and what lies over it.
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

@MainActor @preconcurrency public struct Chart<Content: ChartContent>: View {
  let content: Content
  public init(@ChartContentBuilder content: () -> Content) { self.content = content() }
  public init<Data: RandomAccessCollection, C: ChartContent>(_ data: Data, @ChartContentBuilder content: @escaping (Data.Element) -> C) where Content == ForEach<Data, Data.Element.ID, C>, Data.Element: Identifiable { self.content = ForEach(data, content: content) }
  public init<Data: RandomAccessCollection, ID: Hashable, C: ChartContent>(_ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: @escaping (Data.Element) -> C) where Content == ForEach<Data, ID, C> { self.content = ForEach(data, id: id, content: content) }
  public var body: some View { ChartView(marks: collect(content)) }
}

private enum ConfigKey: EnvironmentKey { static var defaultValue: Config { Config() } }
extension EnvironmentValues { var chart: Config { get { self[ConfigKey.self] } set { self[ConfigKey.self] = newValue } } }

/// The plot as `chartPlotStyle` gets it, and an axis for `chartXAxisStyle`.
@MainActor @preconcurrency public struct ChartPlotContent: View { let view: AnyView; public var body: some View { view } }
@MainActor @preconcurrency public struct ChartAxisContent: View { let view: AnyView; public var body: some View { view } }

/// What a chart tells the views around it.
struct PlotInfo {
  var plot: Anchor<CGRect>?, container: Anchor<CGRect>?, model: Model, scroll: CGPoint
  /// For a proxy that is made before the plot has its place.
  var anchors: Anchors? = nil
}
final class Anchors { var info: PlotInfo? }
enum PlotKey: PreferenceKey {
  static var defaultValue: PlotInfo? { nil }
  static func reduce(value: inout PlotInfo?, nextValue: () -> PlotInfo?) { if value == nil { value = nextValue() } }  // the first chart, as documented
}

struct ChartView: View {
  let marks: Collector
  @Environment(\.self) private var environment
  @State private var scroll = CGPoint.zero
  @State private var plot = CGSize.zero
  @State private var sizes: [Int: CGSize] = [:]
  var body: some View {
    GeometryReader { g in
      if g.size.width > 0 && g.size.height > 0 { Framed(model: model(g.size), scroll: $scroll, plot: $plot, sizes: $sizes) }
    }
    // UNDOCUMENTED: the size where nothing says how large it is.
    .frame(idealWidth: 300, idealHeight: 200)
  }
  private func model(_ size: CGSize) -> Model { let m = Model(marks, environment.chart, environment, size); m.measured = sizes; return m }
}

private enum Edge4: Hashable { case leading, trailing, top, bottom }
private enum Role: Equatable { case plot, axis(Edge4), title(Edge4, Alignment, CGFloat), legend(Edge4, Alignment, CGFloat) }
private struct RoleKey: LayoutValueKey { static let defaultValue = Role.plot }

/// Everything of a chart but what lies over it.
struct Framed: View {
  let model: Model
  @Binding var scroll: CGPoint
  /// How large the plot is, for an axis that is not all there.
  @Binding var plot: CGSize
  @Binding var sizes: [Int: CGSize]
  var body: some View {
    let c = model.config, turned = model.environment.layoutDirection == .rightToLeft
    // All places in here are counted from the left; what is shown gets its own direction back.
    ChartLayout(top: strips(.top) == nil && model.yAxis.contains { !$0.ticks.isEmpty && $0.set.preset != .inset } ? 7 : 0) {
      styled(PlotView(model: model, scroll: $scroll, known: $plot), c.plotStyle.map { f in { f(ChartPlotContent(view: $0)) } }).layoutValue(key: RoleKey.self, value: .plot)
      ForEach([Edge4.bottom, .top, .leading, .trailing], id: \.self) { e in
        if let s = strips(e) {
          let style = e == .bottom || e == .top ? c.xStyle : c.yStyle
          styled(s, style.map { f in { f(ChartAxisContent(view: $0)) } }).layoutValue(key: RoleKey.self, value: .axis(side(e, turned)))
        }
      }
      titles(c.xTitles, isX: true, turned)
      titles(c.yTitles, isX: false, turned)
      legend(c.legend, turned)
    }
    .environment(\.layoutDirection, .leftToRight)
    .overlayPreferenceValue(PlotKey.self, alignment: .topLeading) { p in if let a = p?.container, model.hasAnnotations { GeometryReader { g in Annotations(model: model, plot: g[a], scroll: scroll, sizes: $sizes) } } }
  }
  private func side(_ e: Edge4, _ turned: Bool) -> Edge4 { turned ? e == .leading ? .trailing : e == .trailing ? .leading : e : e }
  private func strips(_ e: Edge4) -> Strip? {
    let isX = e == .top || e == .bottom, k: AxisMarkPosition.Kind = e == .top ? .top : e == .bottom ? .bottom : e == .leading ? .leading : .trailing
    let l = labels(Drawing(model, plot == .zero ? model.size : plot, scroll: scroll), isX) { $0 == k }
    return l.isEmpty ? nil : Strip(model: model, labels: l, isX: isX, isBefore: side(e, model.environment.layoutDirection == .rightToLeft) == .leading || e == .top, scroll: scroll)
  }
  @ViewBuilder private func styled<V: View>(_ v: V, _ f: ((AnyView) -> AnyView)?) -> some View { if let f { f(AnyView(v)) } else { v } }
  @ViewBuilder private func titles(_ t: [Config.Title], isX: Bool, _ turned: Bool) -> some View {
    ForEach(t.indices, id: \.self) { i in
      // UNDOCUMENTED: the title of x is below it in the middle, that of y above the plot at its end.
      let p = t[i].position.side ?? (isX ? SIMD2(0, 1) : SIMD2(0, -1)), e: Edge4 = p.y != 0 ? (p.y < 0 ? .top : .bottom) : p.x < 0 ? .leading : .trailing
      let a = t[i].alignment ?? (p.x != 0 && p.y != 0 ? (p.x < 0 ? .leading : .trailing) : isX ? .center : p.y != 0 ? .trailing : .center)
      Turning(quarters: p.y != 0 ? 0 : p.x < 0 ? -1 : 1) { t[i].view.font(.caption).foregroundStyle(.secondary) }.modifier(Back(model.environment)).layoutValue(key: RoleKey.self, value: .title(side(e, turned), flipped(a, turned), t[i].spacing ?? 4))
    }
  }
  private func flipped(_ a: Alignment, _ turned: Bool) -> Alignment { turned ? Alignment(horizontal: a.horizontal == .leading ? .trailing : a.horizontal == .trailing ? .leading : a.horizontal, vertical: a.vertical) : a }
  @ViewBuilder private func legend(_ l: Config.Legend, _ turned: Bool) -> some View {
    // UNDOCUMENTED: it is below the chart, at its beginning, and 8 points from it.
    let p = l.position.side ?? SIMD2(0, 1), e: Edge4 = p.y != 0 ? (p.y < 0 ? .top : .bottom) : p.x < 0 ? .leading : .trailing
    if l.visibility != .hidden && (l.view != nil || model.hasLegend) {
      let v = l.view ?? AnyView(LegendView(model: model, isTall: p.y == 0))
      v.modifier(Back(model.environment)).layoutValue(key: RoleKey.self, value: .legend(side(e, turned), flipped(l.alignment ?? (p.y != 0 ? (p.x > 0 ? .trailing : .leading) : .top), turned), l.spacing ?? 8))
    }
  }
}
/// What is in a chart is neither turned with it nor configured like it.
struct Back: ViewModifier {
  let direction: LayoutDirection?
  init(_ e: EnvironmentValues) { direction = e.layoutDirection }
  init(direction d: LayoutDirection?) { direction = d }
  func body(content: Content) -> some View { content.transformEnvironment(\.self) { e in if let direction { e.layoutDirection = direction }; e.chart = Config() } }
}

/// The plot gets what the axes, the titles and the legend leave.
private struct ChartLayout: Layout {
  /// Room for half of the topmost label.
  let top: CGFloat
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 300, height: 200)) }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var r = bounds
    // From the outside to the inside: legend, titles, axes.
    func cut(_ e: Edge4, _ v: LayoutSubview, _ a: Alignment, _ space: CGFloat, _ late: Bool = false) -> (CGPoint, UnitPoint, ProposedViewSize) {
      let across = e == .top || e == .bottom, z = v.sizeThatFits(ProposedViewSize(width: across ? r.width : nil, height: across ? nil : r.height))
      let x = a.horizontal == .leading ? r.minX : a.horizontal == .trailing ? r.maxX - z.width : r.midX - z.width / 2
      let y = a.vertical == .top ? r.minY : a.vertical == .bottom ? r.maxY - z.height : r.midY - z.height / 2
      var at = CGPoint(x: x, y: y)
      switch e {
      case .top: at.y = r.minY; r.origin.y += z.height + space; r.size.height -= z.height + space
      case .bottom: at.y = r.maxY - z.height; r.size.height -= z.height + space
      case .leading: at.x = r.minX; r.origin.x += z.width + space; r.size.width -= z.width + space
      case .trailing: at.x = r.maxX - z.width; r.size.width -= z.width + space
      }
      return (at, .topLeading, ProposedViewSize(z))
    }
    for v in subviews { if case .legend(let e, let a, let s) = v[RoleKey.self] { let p = cut(e, v, a, s); v.place(at: p.0, anchor: p.1, proposal: p.2) } }
    for v in subviews { if case .title(let e, let a, let s) = v[RoleKey.self] { let p = cut(e, v, a, s); v.place(at: p.0, anchor: p.1, proposal: p.2) } }
    // How thick the axes are, and then where, as one is as long as the others leave.
    var thick: [Edge4: CGFloat] = [:]
    for v in subviews { if case .axis(let e) = v[RoleKey.self] { let z = v.sizeThatFits(e == .top || e == .bottom ? ProposedViewSize(width: r.width, height: nil) : ProposedViewSize(width: nil, height: r.height)); thick[e] = e == .top || e == .bottom ? z.height : z.width } }
    let t = max(thick[.top] ?? 0, top)
    var plot = CGRect(x: r.minX + (thick[.leading] ?? 0), y: r.minY + t, width: max(0, r.width - (thick[.leading] ?? 0) - (thick[.trailing] ?? 0)), height: max(0, r.height - t - (thick[.bottom] ?? 0)))
    for v in subviews where v[RoleKey.self] == .plot {
      let z = v.sizeThatFits(ProposedViewSize(plot.size))                             // chartPlotStyle may want another one
      plot.size = z
      v.place(at: plot.origin, anchor: .topLeading, proposal: ProposedViewSize(z))
    }
    for v in subviews {
      guard case .axis(let e) = v[RoleKey.self], let k = thick[e] else { continue }
      let f: CGRect
      switch e {
      case .top: f = CGRect(x: plot.minX, y: plot.minY - k, width: plot.width, height: k)
      case .bottom: f = CGRect(x: plot.minX, y: plot.maxY, width: plot.width, height: k)
      case .leading: f = CGRect(x: plot.minX - k, y: plot.minY, width: k, height: plot.height)
      case .trailing: f = CGRect(x: plot.maxX, y: plot.minY, width: k, height: plot.height)
      }
      v.place(at: f.origin, anchor: .topLeading, proposal: ProposedViewSize(f.size))
    }
  }
}

/// Turns a view by quarters, with the room that it then takes.
struct Turning<V: View>: View {
  let quarters: Int, content: V
  init(quarters: Int, @ViewBuilder content: () -> V) { self.quarters = quarters; self.content = content() }
  private struct Swapped: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let z = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.height, height: nil)); return CGSize(width: z.height, height: z.width) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews[0].place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: ProposedViewSize(width: b.height, height: nil)) }
  }
  var body: some View { if quarters == 0 { content } else { Swapped { content.fixedSize().rotationEffect(.degrees(90 * Double(quarters))) } } }
}

// MARK: Labels of an axis

struct LabelShown: Identifiable {
  var id: AnyHashable, view: AnyView, lo: Double, hi: Double, next: Double?, isCentered: Bool, label: AxisLabel, offset: CGSize, isInset: Bool, isAligned: Bool
}
extension [AxisPart] {
  /// How long the tick is where a label stands under it, and not beside it.
  var tick: CGFloat? {
    guard contains(where: { if case .label(let l) = $0.kind { return l.anchor != nil && $0.centered != true }; return false }) else { return nil }
    for p in self { if case .tick(let k) = p.kind, p.centered != true { if case .points(let n) = k { return n }; return 4 } }
    return nil
  }
}
@MainActor func labels(_ d: Drawing, _ isX: Bool, at isHere: (AxisMarkPosition.Kind) -> Bool) -> [LabelShown] {
  let model = d.model
  var all: [LabelShown] = [], known: [AnyHashable: Int] = [:]
  for (n, a) in (isX ? model.xAxis : model.yAxis).enumerated() where isHere(a.position) {
    let isBand = (isX ? model.x : model.y)?.kind == .category
    for t in model.ticks(n, isX: isX, d) {
      for (k, p) in t.parts.enumerated() {
        guard case .label(var l) = p.kind else { continue }
        // UNDOCUMENTED: a label that was put over its line begins where the tick ends.
        if isX, l.anchor != nil, p.centered != true, let n = t.parts.tick { l.v = (l.v ?? 4) + n }
        var v = l.view
        if v == nil { v = AnyView(Text(verbatim: l.format?(t.tick.datum, model.locale) ?? model.text(t.tick.datum, a))) }
        if let s = p.style { v = AnyView(v!.foregroundStyle(s)) }
        if let f = p.font { v = AnyView(v!.font(f)) }
        let q = l.orientation == .vertical ? 1 : l.orientation == .verticalReversed ? -1 : 0
        if q != 0 { let w = v!; v = AnyView(Turning(quarters: q) { w }) }
        if l.collision != .truncate { v = AnyView(v!.fixedSize()) } else { v = AnyView(v!.lineLimit(1)) }
        var id = AnyHashable([AnyHashable(t.tick.datum), AnyHashable(k), AnyHashable(n)])
        let before = known[id, default: 0]
        known[id] = before + 1
        if before > 0 { id = AnyHashable([id, AnyHashable(before)]) }
        all.append(LabelShown(id: id, view: v!, lo: t.tick.lo, hi: t.tick.hi, next: t.tick.next, isCentered: p.centered ?? isBand, label: l, offset: p.offset, isInset: a.set.preset == .inset, isAligned: a.set.preset == .aligned))
      }
    }
  }
  return all
}
private struct LabelKey: LayoutValueKey { static let defaultValue: Int = -1 }

/// The labels at one side of the plot.
struct Strip: View {
  let model: Model, labels: [LabelShown], isX: Bool, isBefore: Bool, scroll: CGPoint
  var body: some View {
    StripLayout(strip: self) {
      ForEach(Array(labels.enumerated()), id: \.element.id) { i, l in l.view.modifier(Back(model.environment)).layoutValue(key: LabelKey.self, value: i) }
    }
    .font(.caption2).foregroundStyle(.secondary)
  }
}
private struct StripLayout: Layout {
  let strip: Strip
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    var w: CGFloat = 0, h: CGFloat = 0
    for v in subviews {
      let l = strip.labels[v[LabelKey.self]], z = v.sizeThatFits(.unspecified)
      if l.isInset && !strip.isX { continue }
      w = max(w, z.width + (l.label.h ?? 4)); h = max(h, z.height + (l.label.v ?? 4))
    }
    return strip.isX ? CGSize(width: proposal.width ?? w, height: h) : CGSize(width: w, height: proposal.height ?? h)
  }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    MainActor.assumeIsolated { place(b, subviews) }
  }
  @MainActor private func place(_ b: CGRect, _ subviews: Subviews) {
    let s = strip, d = Drawing(s.model, s.isX ? CGSize(width: b.width, height: 1) : CGSize(width: 1, height: b.height), scroll: s.scroll), long = s.isX ? b.width : b.height
    guard let r = s.isX ? d.x : d.y else { return }
    let back = s.isX && d.isTurned
    var taken: [(CGFloat, CGFloat)] = []
    // With a higher priority a label is there before the others.
    let order = subviews.map { $0 }.sorted { a, b in
      func p(_ v: LayoutSubview) -> Double { if case .greedy(let p, _) = s.labels[v[LabelKey.self]].label.collision { return p }; return 0 }
      let (i, j) = (a[LabelKey.self], b[LabelKey.self]); return p(a) != p(b) ? p(a) > p(b) : i < j
    }
    for v in order {
      let l = s.labels[v[LabelKey.self]], end = l.lo == l.hi ? l.next ?? l.lo : l.hi, p = r.at(l.lo), q = r.at(end)
      var z = v.sizeThatFits(.unspecified)
      if l.label.collision == .truncate, s.isX { z.width = min(z.width, max(8, abs(q - p) - 4)) }
      let h = l.label.h ?? 4, up = l.label.v ?? 4, size = s.isX ? z.width : z.height
      var at: CGPoint, isGone = false
      if s.isX {
        // UNDOCUMENTED, from the pictures: a label stands 4 points after its line, that of a category in the middle.
        var x = l.isCentered ? (p + q) / 2 - z.width / 2 : back ? p - h - z.width : p + h
        if let a = l.label.anchor { x = (l.isCentered ? (p + q) / 2 : p) - z.width * (back ? 1 - a.x : a.x) }
        if l.isAligned && !l.isCentered { x = max(0, min(long - z.width, x)) }
        at = CGPoint(x: x, y: s.isBefore ? b.height - up - z.height : up)
      } else {
        var y = (l.isCentered ? (p + q) / 2 : p) - z.height / 2
        if let a = l.label.anchor { y = (l.isCentered ? (p + q) / 2 : p) - z.height * a.y }
        if l.isInset { if l.label.anchor == nil && !l.isCentered { y = p - z.height - 2 < 0 ? p + 2 : p - z.height - 2 }; at = CGPoint(x: s.isBefore ? h : -h - z.width, y: y) }
        else {
          let a = l.label.alignment?.horizontal
          // On the left the labels end at the plot, unless they are aligned with the edge of the chart.
          let isEnd = s.isBefore ? !(l.isAligned || a == .leading) : a == .trailing
          at = CGPoint(x: isEnd ? b.width - (s.isBefore ? h : 0) - z.width : s.isBefore ? 0 : h, y: y)
        }
      }
      let from = s.isX ? at.x : at.y, to = from + size, mid = l.isCentered ? (p + q) / 2 : p
      if mid < -0.5 || mid > long + 0.5 { isGone = true }                             // scrolled away
      if l.label.collision != .disabled && !isGone {
        // What does not fit beside the plot or stands on another one is left out.
        if s.isX && !l.isCentered && l.label.anchor == nil && (to > long + 1 || from < -1) { isGone = true }
        var space: CGFloat = s.isX ? 2 : 0
        if case .greedy(_, let m?) = l.label.collision { space = m }
        if taken.contains(where: { from < $0.1 + space && $0.0 < to + space }) { isGone = true }
      }
      if isGone { v.place(at: CGPoint(x: -1e5, y: -1e5), anchor: .topLeading, proposal: .zero); continue }
      taken.append((from, to))
      v.place(at: CGPoint(x: b.minX + at.x + (d.isTurned ? -l.offset.width : l.offset.width), y: b.minY + at.y + l.offset.height), anchor: .topLeading, proposal: ProposedViewSize(z))
    }
  }
}

// MARK: The plot

struct GridCanvas: View {
  let model: Model, size: CGSize, scroll: CGPoint
  private let out: CGFloat = 60
  var body: some View {
    // How high the letters of a label are: a tick is as long as the label beside it.
    let letter = UIFont.preferredFont(forTextStyle: .caption2).lineHeight, d = Drawing(model, size, scroll: scroll)
    Canvas { [model, size, out] g, _ in
      var g = g
      g.translateBy(x: out, y: out)
      MainActor.assumeIsolated {
        for isX in [true, false] {
          guard let r = isX ? d.x : d.y else { continue }
          let long = isX ? size.width : size.height, wide = isX ? size.height : size.width, isBand = r.scale.kind == .category
          for (n, a) in (isX ? model.xAxis : model.yAxis).enumerated() {
            let isFirst = isX ? a.position == .top : (a.position == .leading) != d.isTurned
            for t in model.ticks(n, isX: isX, d) {
              for p in t.parts {
                let isTick: Bool, length: CGFloat
                switch p.kind {
                case .label: continue
                case .grid: isTick = false; length = 0
                case .tick(let l):
                  isTick = true
                  switch l {
                  case .automatic: length = isX ? t.parts.tick ?? letter + 4 : 4
                  case .points(let n): length = n
                  case .label(let e), .longestLabel(let e): length = (isX ? letter + 4 : 24) + e
                  }
                }
                var at: [Double] = [t.tick.lo]
                if p.centered == true { at = [(t.tick.lo + (isBand ? t.tick.hi : t.tick.next ?? t.tick.hi)) / 2] } else if isBand { at = [t.tick.lo, t.tick.hi] }
                // UNDOCUMENTED: hairlines in a light gray; those that stand are dashed, as in the pictures.
                let stroke = p.stroke ?? StrokeStyle(lineWidth: 0.5, dash: isX ? [2, 2] : [])
                for f in at {
                  let c = r.at(f)
                  if c < -0.5 || c > long + 0.5 { continue }
                  let from: CGFloat = isTick ? (isFirst ? -length : wide) : 0, to: CGFloat = isTick ? (isFirst ? 0 : wide + length) : wide
                  var q = Path()
                  q.move(to: isX ? CGPoint(x: c, y: from) : CGPoint(x: from, y: c)); q.addLine(to: isX ? CGPoint(x: c, y: to) : CGPoint(x: to, y: c))
                  q = q.offsetBy(dx: p.offset.width, dy: p.offset.height)
                  if let s = p.style { g.stroke(q, with: .style(s), style: stroke) } else { g.stroke(q, with: .color(Color(uiColor: .systemGray3)), style: stroke) }
                }
              }
            }
          }
        }
      }
    }
    .padding(-out).allowsHitTesting(false)
  }
}

struct PlotView: View {
  let model: Model
  @Binding var scroll: CGPoint
  @Binding var known: CGSize
  @State private var position = ScrollPosition()
  @State private var start = Started()
  private final class Started { var at: _ApxDatum??, y: _ApxDatum??, told: [_ApxDatum?] = [nil, nil], isDone = false; let anchors = Anchors() }
  var body: some View {
    GeometryReader { g in
      let c = model.config
      ZStack(alignment: .topLeading) {
        GridCanvas(model: model, size: g.size, scroll: scroll)
        MarkCanvas(model, g.size, scroll)
        MarkElements(model: model, size: g.size, scroll: scroll).allowsHitTesting(false)
        if c.scrolls.isEmpty { touch(Color.clear.anchorPreference(key: PlotKey.self, value: .bounds) { PlotInfo(plot: $0, container: $0, model: model, scroll: .zero) }, g.size) }
        else { scroller(g.size) }
      }
    }
  }
  /// The scroll view has nothing in it: it says where the plot is, and the canvas has only what is seen of it.
  private func scroller(_ size: CGSize) -> some View {
    let c = model.config, (kx, ky) = model.zoom, whole = CGSize(width: size.width * kx, height: size.height * ky)
    return ScrollView(c.scrolls) {
      touch(Color.clear.anchorPreference(key: PlotKey.self, value: .bounds) { PlotInfo(plot: $0, container: nil, model: model, scroll: scroll) }.frame(width: whole.width, height: whole.height), size)
    }
    .scrollPosition($position)
    .scrollTargetBehavior(Resting(model: model, size: size, anchors: start.anchors))
    .onScrollGeometryChange(for: CGPoint.self, of: { $0.contentOffset }) { _, now in
      if start.isDone { scroll = now; tell(now, size) }
    }
    .transformAnchorPreference(key: PlotKey.self, value: .bounds) { $0?.container = $1 }
    .backgroundPreferenceValue(PlotKey.self) { i in noted(i) }
    .onAppear { begin(size, whole) }
    .onChange(of: model.xAxis.contains(where: \.isLong) || model.yAxis.contains(where: \.isLong) ? size : .zero, initial: true) { _, n in if known != n { known = n } }
    .onChange(of: c.xScroll.now) { _, n in if let n, n != start.told[0] { go(n, nil, size, whole) } }
    .onChange(of: c.yScroll.now) { _, n in if let n, n != start.told[1] { go(nil, n, size, whole) } }
  }
  private func noted(_ i: PlotInfo?) -> EmptyView { start.anchors.info = i; return EmptyView() }
  private func begin(_ size: CGSize, _ whole: CGSize) {
    if start.isDone { return }
    start.isDone = true
    let c = model.config, turned = model.environment.layoutDirection == .rightToLeft
    var p = CGPoint(x: turned ? whole.width - size.width : 0, y: 0)
    if let q = place(c.xScroll.now ?? c.xScroll.initial, .horizontal, size, whole) { p.x = q }
    if let q = place(c.yScroll.now ?? c.yScroll.initial, .vertical, size, whole) { p.y = q }
    else if let y = model.y, y.kind != .category { p.y = whole.height - size.height }  // UNDOCUMENTED: numbers begin at the bottom
    if p != .zero { scroll = p; position.scrollTo(point: p) }
  }
  /// The offset at which a value is at the start of what is seen: on the left, or at the bottom for numbers of y. UNDOCUMENTED for y.
  private func place(_ d: _ApxDatum?, _ a: Axis, _ size: CGSize, _ whole: CGSize) -> CGFloat? {
    let r = Drawing(model, size)
    guard let d, let r = a == .horizontal ? r.x : r.y, let f = r.scale.band(d)?.0 else { return nil }
    let long = a == .horizontal ? size.width : size.height, all = a == .horizontal ? whole.width : whole.height
    let isEnd = a == .horizontal ? model.environment.layoutDirection == .rightToLeft : r.scale.kind != .category
    let at = a == .vertical && r.scale.kind == .category ? r.at(r.scale.band(d)!.1) : r.at(f)
    return max(0, min(all - long, isEnd ? at - long : at))
  }
  private func go(_ x: _ApxDatum?, _ y: _ApxDatum?, _ size: CGSize, _ whole: CGSize) {
    var p = scroll
    if let q = place(x, .horizontal, size, whole) { p.x = q }
    if let q = place(y, .vertical, size, whole) { p.y = q }
    if p != scroll { position.scrollTo(point: p) }
  }
  private func tell(_ o: CGPoint, _ size: CGSize) {
    let c = model.config, d = Drawing(model, size, scroll: o)
    if let t = c.xScroll.tell, let r = d.x, let v = r.scale.datum(at: max(0, min(1, r.fraction(d.isTurned ? size.width : 0) + (r.scale.kind == .category ? 1e-6 : 0)))) { start.told[0] = t(aligned(v, r, .horizontal)) }
    if let t = c.yScroll.tell, let r = d.y, let v = r.scale.datum(at: max(0, min(1, r.fraction(r.scale.kind == .category ? 1 : size.height)))) { start.told[1] = t(aligned(v, r, .vertical)) }
  }

  /// The scroll rests at a whole pixel: the value that it was aligned with is less than one away from there, and is what the app is told.
  private func aligned(_ v: _ApxDatum, _ r: Ruler, _ a: Axis) -> _ApxDatum {
    guard let b = model.config.behavior as? ValueAlignedChartScrollTargetBehavior, let to = a == .horizontal ? b.x : b.y, let n = v.number, n.isFinite, r.scale.kind != .category else { return v }
    let near = to.near(n, r.scale, page: .infinity)
    guard let p = r.scale.fraction(n), let q = r.scale.fraction(near), abs(r.at(p) - r.at(q)) < 1 / max(1, model.environment.displayScale) else { return v }
    return v.at(near)
  }

  /// What the fingers do. UNDOCUMENTED: a value is selected for as long as the finger is on the plot; a range is what it was drawn over,
  /// until the next tap. (On a device it takes two fingers for a range, and in a chart that scrolls a longer press.)
  @ViewBuilder private func touch<V: View>(_ v: V, _ size: CGSize) -> some View {
    let c = model.config, values = c.selectX != nil || c.selectY != nil || c.selectAngle != nil, ranges = c.rangesX || c.rangesY
    let p = ChartProxy(info: PlotInfo(plot: nil, container: nil, model: model, scroll: scroll), size: size)
    let own = AnyView(v.contentShape(Rectangle()).overlayPreferenceValue(PlotKey.self) { i in
      // Above the plot, as the app may ask at once where that is, which is known when the plot was laid out.
      if let g = c.gesture, let i { g(ChartProxy(info: PlotInfo(plot: i.plot, container: i.container, model: model, scroll: scroll, anchors: start.anchors), size: size), AnyView(Color.clear.contentShape(Rectangle()))) }
    })
    if !values && !ranges { own.allowsHitTesting(c.gesture != nil || !c.scrolls.isEmpty) }
    else {
      let far: CGFloat = c.scrolls.isEmpty ? 0 : 1
      if c.scrolls.isEmpty {
        own.simultaneousGesture(DragGesture(minimumDistance: far).onChanged { d in
          if ranges { p.range(d.startLocation, d.location, isTap: hypot(d.translation.width, d.translation.height) < 6) }
          if values { p.select(d.location) }
        }.onEnded { _ in if values { p.unselect() } })
      } else {
        own.simultaneousGesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture(minimumDistance: 0)).onChanged { s in
          if case .second(true, let d?) = s { if values { p.select(d.location) }; if ranges { p.range(d.startLocation, d.location, isTap: false) } }
        }.onEnded { _ in if values { p.unselect() } })
      }
    }
  }
}

// MARK: The marks for VoiceOver

struct MarkElements: UIViewRepresentable {
  let model: Model, size: CGSize, scroll: CGPoint
  final class V: UIView {
    var made: () -> [Any] = { [] }
    private var known: [Any]?
    func new(_ f: @escaping () -> [Any]) { made = f; known = nil }
    private var elements: [Any] { if let k = known { return k }; let k = made(); known = k; return k }
    override var isAccessibilityElement: Bool { get { false } set {} }
    override var accessibilityElements: [Any]? { get { elements } set {} }
    override func accessibilityElementCount() -> Int { elements.count }
    override func accessibilityElement(at i: Int) -> Any? { elements.indices.contains(i) ? elements[i] : nil }
    override func index(ofAccessibilityElement e: Any) -> Int { elements.firstIndex { ($0 as AnyObject) === (e as AnyObject) } ?? NSNotFound }
  }
  func makeUIView(context: Context) -> V { let v = V(); v.isUserInteractionEnabled = false; return v }
  func updateUIView(_ v: V, context: Context) {
    // Made when somebody asks: nobody pays for them otherwise.
    v.new { [weak v, model, size, scroll] in
      guard let v else { return [] }
      let d = Drawing(model, size, scroll: scroll), whole = CGRect(origin: .zero, size: size)
      return model.marks.indices.compactMap { i in
        let l = model.marks[i].look
        guard !l.isHidden, model.marks[i].kind != .function || l.label != nil, var r = d.bounds(i) else { return nil }
        if r.width < 8 { r = r.insetBy(dx: (r.width - 8) / 2, dy: 0) }
        if r.height < 8 { r = r.insetBy(dx: 0, dy: (r.height - 8) / 2) }
        if !model.config.scrolls.isEmpty { r = r.intersection(whole); if r.isNull || r.isEmpty { return nil } }
        let e = UIAccessibilityElement(accessibilityContainer: v), (label, value) = model.words(i)
        e.accessibilityLabel = label; e.accessibilityValue = value; e.accessibilityIdentifier = l.identifier
        e.accessibilityFrameInContainerSpace = r
        return e
      }
    }
  }
}

// MARK: Annotations

extension Model { var hasAnnotations: Bool { groups.contains { if case .annotation = $0.kind { return true }; return false } } }
struct Pin {
  var target: CGRect, side: SIMD2<Int>, alignment: Alignment, space: CGFloat, x: CGRect?, y: CGRect?
  func place(_ z: CGSize) -> CGPoint {
    let p = self, t = target
    func one(_ s: Int, _ a: CGFloat, _ e: CGFloat, _ w: CGFloat, _ align: Int) -> CGFloat { s < 0 ? a - p.space - w : s > 0 ? e + p.space : align < 0 ? a : align > 0 ? e - w : (a + e) / 2 - w / 2 }
    var at = CGPoint(x: one(p.side.x, t.minX, t.maxX, z.width, p.alignment.horizontal == .leading ? -1 : p.alignment.horizontal == .trailing ? 1 : 0),
                     y: one(p.side.y, t.minY, t.maxY, z.height, p.alignment.vertical == .top ? -1 : p.alignment.vertical == .bottom ? 1 : 0))
    if let r = p.x { at.x = max(r.minX, min(r.maxX - z.width, at.x)) }
    if let r = p.y { at.y = max(r.minY, min(r.maxY - z.height, at.y)) }
    return at
  }
}
private struct PinKey: LayoutValueKey { static let defaultValue: Pin? = nil }
private struct Pinned: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for v in subviews {
      guard let p = v[PinKey.self] else { continue }
      let z = v.sizeThatFits(p.side == SIMD2(0, 0) ? ProposedViewSize(p.target.size) : .unspecified), at = p.place(z)
      v.place(at: CGPoint(x: b.minX + at.x, y: b.minY + at.y), anchor: .topLeading, proposal: ProposedViewSize(z))
    }
  }
}
private struct Annotations: View {
  let model: Model, plot: CGRect, scroll: CGPoint
  @Binding var sizes: [Int: CGSize]
  var body: some View {
    GeometryReader { g in
      let d = Drawing(model, plot.size, scroll: scroll), all = pins(d, g.size)
      Pinned { ForEach(all, id: \.id) { p in measured(p.id, p.view.modifier(Back(model.environment))).layoutValue(key: PinKey.self, value: p.pin) } }
    }
  }
  @ViewBuilder private func measured(_ n: Int, _ v: some View) -> some View {
    if model.padded(n) != nil { v.onGeometryChange(for: CGSize.self, of: { $0.size }) { z in if sizes[n] != z { sizes[n] = z } } } else { v }
  }
  private func pins(_ d: Drawing, _ whole: CGSize) -> [(id: Int, view: AnyView, pin: Pin)] {
    d.targets.sorted { $0.key < $1.key }.compactMap { n, t in
      guard case .annotation(let a) = model.groups[n].kind else { return nil }
      if !model.config.scrolls.isEmpty, !CGRect(origin: .zero, size: plot.size).insetBy(dx: -1, dy: -1).intersects(t.rect.insetBy(dx: -0.5, dy: -0.5)) { return nil }
      var pin = d.pin(a, t)
      let size = pin.target.size
      pin.target = pin.target.offsetBy(dx: plot.minX, dy: plot.minY)
      // UNDOCUMENTED: what does not fit is moved into the chart.
      func fit(_ s: AnnotationOverflowResolution.Strategy?) -> CGRect? {
        switch s?.kind ?? .automatic {
        case .disabled: return nil
        case .fit(let b) where b.kind == .plot: return plot
        default: return CGRect(origin: .zero, size: whole)                             // with padScale it is there, if the scale could make the room
        }
      }
      pin.x = fit(a.overflow?.x); pin.y = fit(a.overflow?.y)
      return (n, a.content(AnnotationContext(targetSize: size)), pin)
    }
  }
}
extension Drawing {
  /// What each annotation is for: all marks of its group, and the first of them.
  var targets: [Int: (rect: CGRect, first: Int)] {
    var all: [Int: (rect: CGRect, first: Int)] = [:]
    for i in model.marks.indices { for n in model.marks[i].look.groups { if case .annotation = model.groups[n].kind, let r = bounds(i) { all[n] = (all[n]?.rect.union(r) ?? r, all[n]?.first ?? i) } } }
    return all
  }
  func pin(_ a: Annotation, _ t: (rect: CGRect, first: Int)) -> Pin {
    let m = model.marks[t.first]
    var r = t.rect
    // UNDOCUMENTED: by itself an annotation is above its mark, at the end of a bar that lies, and in the middle of a sector.
    var side = a.position.side ?? (m.kind == .sector ? SIMD2(0, 0) : Model.measured(m) == .horizontal ? SIMD2(1, 0) : SIMD2(0, -1))
    if isTurned { side.x = -side.x }
    // UNDOCUMENTED: over a sector stands where the sector is, which is not the middle of what is around it.
    if m.kind == .sector, side == SIMD2(0, 0), a.alignment == .center { let c = center(ofSector: t.first); r = CGRect(x: c.x - r.width / 2, y: c.y - r.height / 2, width: r.width, height: r.height) }
    var align = a.alignment
    if isTurned { align.horizontal = align.horizontal == .leading ? .trailing : align.horizontal == .trailing ? .leading : align.horizontal }
    return Pin(target: r, side: side, alignment: align, space: a.spacing ?? 4, x: nil, y: nil)  // UNDOCUMENTED: 4 points are between it and the mark
  }
}

// MARK: Room for annotations

extension Model {
  /// The directions in which the scale makes room for an annotation.
  func padded(_ n: Int) -> (x: Bool, y: Bool)? {
    guard case .annotation(let a) = groups[n].kind, let o = a.overflow, o.x.padsScale || o.y.padsScale else { return nil }
    return (o.x.padsScale, o.y.padsScale)
  }
  /// UNDOCUMENTED: how `padScale` makes room. The domain stays as it is and takes less of the plot, so that the annotation fits in the plot.
  func room(_ size: CGSize) -> Room {
    if measured.isEmpty { return Room() }
    if let r = rooms, r.size == size { return r.room }
    var room = Room()
    let all = measured.compactMap { n, z in groups.indices.contains(n) ? padded(n).map { (n, z, $0) } : nil }
    // As much as is missing; then the marks are elsewhere, and some is missing again.
    for _ in 0 ..< 4 where !all.isEmpty {
      let d = Drawing(self, size, room: room), targets = d.targets
      var more = Room()
      for (n, z, on) in all {
        guard case .annotation(let a) = groups[n].kind, let t = targets[n] else { continue }
        let at = d.pin(a, t).place(z)
        /// What is missing before and after it, in a plot of this length; `p`, `q`: the ends of the mark.
        func one(_ r: Ruler?, _ from: CGFloat, _ to: CGFloat, _ p: CGFloat, _ q: CGFloat) -> (CGFloat, CGFloat) {
          guard let r, case .padding = r.scale.places, r.length > 1 else { return (0, 0) }
          // Moving an end moves a place by as much of it as the place is near to the end.
          func need(_ k: CGFloat, _ f: Double) -> CGFloat { k <= 0.01 ? 0 : k / CGFloat(max(0.1, min(1, f))) }
          let first = need(-from, abs(r.fraction(r.length) - r.fraction(from < 0 ? p : 0))), last = need(to - r.length, abs(r.fraction(q) - r.fraction(0)))
          return r.flips ? (last, first) : (first, last)
        }
        if on.x { let m = one(d.x, at.x, at.x + z.width, t.rect.minX, t.rect.maxX); more.x = (max(more.x.0, m.0), max(more.x.1, m.1)) }
        if on.y { let m = one(d.y, at.y, at.y + z.height, t.rect.minY, t.rect.maxY); more.y = (max(more.y.0, m.0), max(more.y.1, m.1)) }
      }
      if more.x.0 + more.x.1 + more.y.0 + more.y.1 < 0.1 { break }
      func add(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ long: CGFloat) -> (CGFloat, CGFloat) { let s = a.0 + b.0, e = a.1 + b.1, k = min(1, long * 0.8 / max(1, s + e)); return (s * k, e * k) }
      room = Room(x: add(room.x, more.x, d.x?.length ?? 0), y: add(room.y, more.y, d.y?.length ?? 0))
    }
    rooms = (size, room)
    return room
  }
}
/// More space at the start and at the end of the scales.
struct Room { var x: (CGFloat, CGFloat) = (0, 0), y: (CGFloat, CGFloat) = (0, 0) }

// MARK: Legend

extension Model {
  private func field(_ f: (Look) -> Field?) -> Field? { for m in marks { if let x = f(m.look) { return x } }; return nil }
  var paintField: Field? { field { if case .by(let f)? = $0.paint { return f }; return nil } }
  var symbolField: Field? { field { if case .by(let f)? = $0.symbol { return f }; return nil } }
  var lineField: Field? { field { if case .by(let f)? = $0.line { return f }; return nil } }
  var sizeField: Field? { field { if case .by(let f)? = $0.size { return f }; return nil } }
  var hasLegend: Bool { paintField != nil || symbolField != nil || lineField != nil || sizeField != nil }
}
struct LegendView: View {
  let model: Model, isTall: Bool
  private struct Entry: Identifiable { var id: Int, value: _ApxDatum, style: AnyShapeStyle, shape: AnyChartSymbolShape?, line: StrokeStyle?, area: CGFloat }
  var body: some View {
    let g = groups()
    return VStack(alignment: .leading, spacing: 4) {
      ForEach(g.indices, id: \.self) { i in
        Flow(isTall: isTall) {
          ForEach(g[i]) { e in
            HStack(spacing: 4) {
              ZStack { if let l = e.line { Path { $0.move(to: CGPoint(x: 0, y: 4)); $0.addLine(to: CGPoint(x: 16, y: 4)) }.stroke(e.style, style: l).frame(width: 16, height: 8) } else if let s = e.shape { s.path(at: CGPoint(x: 5, y: 5), area: e.area).fill(e.style).frame(width: 10, height: 10) } }
              Text(verbatim: model.text(e.value))
            }
          }
        }
      }
      if let c = model.colors, let s = c.scale, model.paintField != nil {
        // Numbers have a strip of all colors.
        HStack(spacing: 4) {
          Text(verbatim: model.text(s.kind == .date ? .date(s.ends.0) : .number(s.ends.0)))
          LinearGradient(stops: (0 ... 8).map { i in Gradient.Stop(color: color(c, s, Double(i) / 8), location: CGFloat(i) / 8) }, startPoint: .leading, endPoint: .trailing).frame(width: 80, height: 8).clipShape(Capsule())
          Text(verbatim: model.text(s.kind == .date ? .date(s.ends.1) : .number(s.ends.1)))
        }
      }
    }
    .font(.caption).foregroundStyle(.secondary)
  }
  private func color(_ c: VisualScale<AnyShapeStyle>, _ s: Scale, _ f: Double) -> Color { s.datum(at: f).flatMap { model.mixed?($0) } ?? .blue }
  /// What is told by a color and by a symbol at once is said once.
  private func groups() -> [[Entry]] {
    var all: [[Entry]] = []
    let circle = AnyChartSymbolShape(BasicChartSymbolShape(kind: .circle)), plain = AnyShapeStyle(.secondary)
    let paint = model.paintField != nil && model.colors?.scale == nil ? model.colors : nil, symbol = model.symbolField != nil ? model.symbols : nil, line = model.lineField != nil ? model.lines : nil
    var usedSymbol = false, usedLine = false
    if let p = paint {
      usedSymbol = symbol?.values == p.values; usedLine = line?.values == p.values && !usedSymbol
      all.append(p.values.enumerated().map { i, v in Entry(id: i, value: v, style: p(v) ?? plain, shape: usedSymbol ? symbol?(v) : circle, line: usedLine ? line?(v) : nil, area: 50) })
    }
    if let s = symbol, !usedSymbol { all.append(s.values.enumerated().map { i, v in Entry(id: i, value: v, style: plain, shape: s(v), line: nil, area: 50) }) }
    if let l = line, !usedLine { all.append(l.values.enumerated().map { i, v in Entry(id: i, value: v, style: plain, shape: nil, line: l(v), area: 50) }) }
    if model.sizeField != nil, let z = model.sizes {
      let v: [_ApxDatum] = z.scale.map { s in [0, 0.5, 1].compactMap { s.datum(at: $0) } } ?? z.values
      all.append(v.enumerated().map { i, v in Entry(id: i, value: v, style: plain, shape: circle, line: nil, area: min(78, z(v) ?? 50)) })
    }
    return all
  }
}
private struct Flow: Layout {
  let isTall: Bool
  private func rows(_ w: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
    var at: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, wide: CGFloat = 0
    for v in s {
      let z = v.sizeThatFits(.unspecified)
      if !at.isEmpty && (isTall || x + z.width > w + 0.5) { x = 0; y += line + 4; line = 0 }
      at.append(CGPoint(x: x, y: y)); x += z.width + 12; line = max(line, z.height); wide = max(wide, x - 12)
    }
    return (at, CGSize(width: wide, height: y + line))
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).1 }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (v, p) in zip(subviews, rows(b.width, subviews).0) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), anchor: .topLeading, proposal: .unspecified) }
  }
}

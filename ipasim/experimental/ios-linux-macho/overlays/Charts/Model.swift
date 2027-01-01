// From the marks to a picture without a size: the scales, what stacks on what, and where every mark is as a part of the plot.
import CoreGraphics
import Foundation
import SwiftUI

/// What the modifiers around a chart said.
struct Config {
  var x = ScaleSaid(), y = ScaleSaid()
  /// Nil: the axis that a chart has when nothing is said.
  var xAxis: [AxisSet]?, yAxis: [AxisSet]?, xHidden = false, yHidden = false
  var xTitles: [Title] = [], yTitles: [Title] = []
  var xStyle: ((ChartAxisContent) -> AnyView)?, yStyle: ((ChartAxisContent) -> AnyView)?, plotStyle: ((ChartPlotContent) -> AnyView)?
  var colors = VisualSaid<AnyShapeStyle>(), lines = VisualSaid<StrokeStyle>(), symbols = VisualSaid<AnyChartSymbolShape>(), sizes = VisualSaid<CGFloat>()
  var legend = Legend()
  var scrolls: Axis.Set = [], xScroll = ScrollSaid(), yScroll = ScrollSaid(), behavior: (any ChartScrollTargetBehavior)?
  var selectX: ((_ApxDatum?) -> Void)?, selectY: ((_ApxDatum?) -> Void)?, selectAngle: ((_ApxDatum?) -> Void)?
  var selectXs: ((_ApxDatum, _ApxDatum)?) -> Void = { _ in }, selectYs: ((_ApxDatum, _ApxDatum)?) -> Void = { _ in }, rangesX = false, rangesY = false
  var gesture: ((ChartProxy, AnyView) -> AnyView)?

  struct Title { var view: AnyView, position: AnnotationPosition, alignment: Alignment?, spacing: CGFloat? }
  struct Legend { var visibility = Visibility.automatic, position = AnnotationPosition.automatic, alignment: Alignment?, spacing: CGFloat?, view: AnyView? }
  struct ScrollSaid { var visible: Double?, initial: _ApxDatum?, now: _ApxDatum?, tell: ((_ApxDatum) -> _ApxDatum?)? }
}
/// What an app said about colors, symbols and the like.
struct VisualSaid<V> {
  var domain: _ApxDomain?, range: [V]?, map: ((_ApxDatum) -> V?)?, mapped: [_ApxDatum]?, type: ScaleType.Kind?
  /// The range as colors, where that is what it was.
  var colors: [Color]?
}
/// A scale whose results are not places.
struct VisualScale<V> {
  var values: [_ApxDatum] = [], index: [_ApxDatum: Int] = [:], range: [V], map: ((_ApxDatum) -> V?)?
  /// For numbers and dates: how far along the range they are.
  var scale: Scale?
  /// Between two results, when there is such a thing.
  var mix: ((V, V, Double) -> V)?
  func callAsFunction(_ d: _ApxDatum) -> V? {
    if let map { return map(d) }
    if let scale {
      guard let f = scale.fraction(d), !range.isEmpty else { return nil }
      let at = max(0, min(1, f)) * Double(range.count - 1), i = min(range.count - 1, Int(at))
      if let mix, i + 1 < range.count { return mix(range[i], range[i + 1], at - Double(i)) }
      return range[Int(at.rounded())]
    }
    guard let i = index[d], !range.isEmpty else { return nil }
    return range[i % range.count]                                                     // more values than colors: they begin again
  }
}

/// Where a mark is in one direction, in parts of the plot.
enum Side {
  /// A category, a unit or a value: how much of it the mark takes is said by its dimension. `part`: beside others (`position(by:)`).
  case band(MarkDimension, automatic: MarkDimension, part: Int, of: Int, span: MarkDimension)
  case span                       // from one value to another
  case points(CGFloat?, CGFloat?) // places in the plot
  case middle(CGFloat?)
}
struct Spot { var xSide = Side.points(nil, nil), ySide = Side.points(nil, nil), at = SIMD4<Double>(0, 1, 0, 1), isGood = true }

/// What is drawn as one: a mark, or all that belong to a line.
struct Item { var marks: [Int], look: Look, kind: Mark.Kind }

struct Tick { var datum: _ApxDatum, lo: Double, hi: Double, next: Double?, value: AxisValue }
typealias TickDrawn = (tick: Tick, parts: [AxisPart])
/// The values of an axis: made when they are asked for, as there may be very many of them.
enum TickValues {
  case list([_ApxDatum]), dates([Double]), steps(Grid, first: Double, count: Int)
  var count: Int { switch self { case .list(let d): return d.count; case .dates(let d): return d.count; case .steps(_, _, let n): return n } }
  subscript(i: Int) -> _ApxDatum { switch self { case .list(let d): return d[i]; case .dates(let d): return .date(d[i]); case .steps(let g, let first, _): return .number(g.at(first + Double(i))) } }
  /// Those that lie in a part of the scale.
  func between(_ part: ClosedRange<Double>, _ s: Scale) -> [Int] {
    if case .list(let d) = self { return d.indices.filter { s.band(d[$0]).map { $0.1 >= part.lowerBound && $0.0 <= part.upperBound } ?? false } }
    guard count > 0, let p = s.datum(at: max(0, min(1, part.lowerBound)))?.number, let q = s.datum(at: max(0, min(1, part.upperBound)))?.number else { return [] }
    func after(_ v: Double) -> Int { var a = 0, b = count; while a < b { let m = (a + b) / 2; if self[m].number! < v { a = m + 1 } else { b = m } }; return a }
    return Array(max(0, after(min(p, q)) - 1) ..< min(count, after(max(p, q)) + 1))
  }
}
struct AxisDrawn {
  var set: AxisSet, position: AxisMarkPosition.Kind, digits = 0, step: CalendarStep? = nil
  var values = TickValues.list([]), isX = true, calendar = Calendar.autoupdatingCurrent, unit: CalendarStep? = nil
  /// All of them, or of very many those that say how much room the labels take.
  var ticks: [(index: Int, tick: TickDrawn)] = []
  /// So many are all there from the beginning.
  static let few = 200
  var isLong: Bool { values.count > AxisDrawn.few }
}

/// How the marks of one direction are measured.
private struct Span { var lo: Double, hi: Double }
/// What the values of one direction are, for its scale.
private struct Values {
  var first: _ApxDatum?, unit: DateUnit?, categories: [_ApxDatum] = [], numbers: [Double] = []
  private var seen: Set<_ApxDatum> = []
  mutating func add(_ f: Field, isMeasured: Bool = false) {
    if first == nil { first = f.datum }
    if unit == nil { unit = f.unit }
    if f.datum.isCategory { if seen.insert(f.datum).inserted { categories.append(f.datum) } }
    else if !isMeasured, let n = f.datum.number { numbers.append(n) }
    if !isMeasured, let n = f.end?.number { numbers.append(n) }
  }
  mutating func add(_ p: Place, isMeasured: Bool) {
    switch p { case .at(let f): add(f, isMeasured: isMeasured); case .between(let a, let b): add(a, isMeasured: isMeasured); add(b, isMeasured: isMeasured); default: break }
  }
}

@MainActor final class Model {
  let marks: [Mark], groups: [Group], config: Config, environment: EnvironmentValues, size: CGSize
  /// How large the annotations are that the scales make room for.
  var measured: [Int: CGSize] = [:]
  var rooms: (size: CGSize, room: Room)?
  var x: Scale?, y: Scale?
  /// The smallest distance of two values that have no step, in parts of the scale.
  private(set) var gapX = 0.0, gapY = 0.0
  private(set) var spots: [Spot] = [], items: [Item] = []
  /// Bars and areas along the direction that is measured.
  private var spanX: [Span?], spanY: [Span?]
  /// The last bars of their stacks.
  private(set) var ends: Set<Int> = []
  private var angles: [Int: Span] = [:]
  private(set) var total = 0.0
  var colors: VisualScale<AnyShapeStyle>?, lines: VisualScale<StrokeStyle>?, symbols: VisualScale<AnyChartSymbolShape>?, sizes: VisualScale<CGFloat>?
  private(set) var xAxis: [AxisDrawn] = [], yAxis: [AxisDrawn] = []
  /// Those of the masks.
  private(set) var masks: [Int: Model] = [:]
  var locale: Locale { environment.locale }

  init(_ c: Collector, _ config: Config, _ e: EnvironmentValues, _ size: CGSize, inside: Model? = nil) {
    marks = c.marks; groups = c.groups; self.config = config; environment = e; self.size = size
    spanX = Array(repeating: nil, count: c.marks.count); spanY = spanX
    items = Model.items(marks)
    stack()
    if let inside { x = inside.x; y = inside.y; colors = inside.colors; symbols = inside.symbols; sizes = inside.sizes; lines = inside.lines }
    else { (x, xAxis) = scale(.horizontal); (y, yAxis) = scale(.vertical); visuals() }
    gapX = gap(.horizontal, x); gapY = gap(.vertical, y)
    spots = marks.indices.map(spot)
    for (i, g) in groups.enumerated() { if case .mask(let m) = g.kind { masks[i] = Model(m, config, e, size, inside: inside ?? self) } }
  }

  // MARK: Lines and areas

  /// What makes marks one line: the series, or without one how they look.
  private struct Key: Hashable { var kind: Mark.Kind, series: _ApxDatum?, paint: _ApxDatum? = nil, symbol: _ApxDatum? = nil, line: _ApxDatum? = nil, beside: [_ApxDatum] = [], style: AnyHashable? = nil }
  private static func items(_ marks: [Mark]) -> [Item] {
    var items: [Item] = [], of: [Key: Int] = [:], last: (look: Look, kind: Mark.Kind, item: Int)?
    for (i, m) in marks.enumerated() {
      guard m.kind == .line || m.kind == .area else { items.append(Item(marks: [i], look: m.look, kind: m.kind)); continue }
      // Most follow one that looks just as they do.
      if m.series == nil, let l = last, l.look.isSame(m.look), l.kind == m.kind { items[l.item].marks.append(i); continue }
      var k = Key(kind: m.kind, series: m.series?.datum)
      if m.series == nil {
        if case .by(let f)? = m.look.paint { k.paint = f.datum }
        if case .by(let f)? = m.look.symbol { k.symbol = f.datum }
        if case .by(let f)? = m.look.line { k.line = f.datum }
        k.beside = m.look.position.map { $0.value.datum }
        if case .style(_, let s)? = m.look.paint { k.style = s }
      }
      let n = of[k] ?? items.count
      if n < items.count { items[n].marks.append(i) } else { of[k] = n; items.append(Item(marks: [i], look: m.look, kind: m.kind)) }
      if m.series == nil { last = (m.look, m.kind, n) }
    }
    return items
  }

  // MARK: Stacks

  /// The direction in which a bar or an area is measured from zero: that of its number.
  static func measured(_ m: Mark) -> Axis? {
    func plain(_ p: Place) -> Bool { if case .at(let f) = p, case .number = f.datum, f.end == nil { return true }; return false }
    func set(_ p: Place) -> Bool { if case .at = p { return true }; return false }
    if m.kind == .area { if case .between = m.x { return nil }; if case .between = m.y { return nil } }
    if m.kind != .bar && m.kind != .area { return nil }
    if set(m.x), set(m.y) { return plain(m.y) ? .vertical : plain(m.x) ? .horizontal : nil }
    if set(m.x), case .points = m.y { return plain(m.x) ? .horizontal : nil }
    if set(m.y), case .points = m.x { return plain(m.y) ? .vertical : nil }
    return nil
  }
  private struct Pile: Hashable { var kind: Mark.Kind, axis: Axis, base: _ApxDatum?, to: _ApxDatum?, beside: [_ApxDatum] }
  private func stack() {
    var piles: [Pile: [Int]] = [:], order: [Pile] = []
    var areas: [Axis: [Item]] = [:]
    for it in items {
      for i in it.marks {
        let m = marks[i]
        if m.kind == .sector { let n = m.angle?.datum.number ?? 0, v = n.isFinite ? max(0, n) : 0; angles[i] = Span(lo: total, hi: total + v); total += v; continue }
        guard let a = Model.measured(m) else { continue }
        let v = (a == .vertical ? m.y : m.x).field?.datum.number ?? 0, base = (a == .vertical ? m.x : m.y).field
        set(i, a, 0, v)
        if !v.isFinite { continue }                                                    // nothing stands on what is no number
        if (m.stacking ?? .standard) == .unstacked { continue }
        if m.kind == .area { if areas[a]?.last?.marks[0] != it.marks[0] { areas[a, default: []].append(it) }; continue }
        let p = Pile(kind: m.kind, axis: a, base: base?.datum, to: base?.end, beside: m.look.position.map { $0.value.datum })
        if piles[p] == nil { order.append(p) }
        piles[p, default: []].append(i)
      }
    }
    for p in order {
      let all = piles[p]!, sum = all.reduce(0) { $0 + abs(value($1, p.axis)) }
      var up = 0.0, down = 0.0
      for i in all {
        let v = value(i, p.axis)
        if v < 0 { set(i, p.axis, down, down + v); down += v } else { set(i, p.axis, up, up + v); up += v }
      }
      if let i = all.last(where: { value($0, p.axis) > 0 }) { ends.insert(i) }
      if let i = all.last(where: { value($0, p.axis) < 0 }) { ends.insert(i) }
      let how = marks[all[0]].stacking ?? .standard
      for i in all { move(i, p.axis, how, sum, up + down) }
    }
    for (a, all) in areas {
      // An area stands on those before it; where they have no value of their own at a place it is between their neighbors'.
      var under: [[(Double, Double)]] = []
      func base(_ m: Mark) -> Double { let f = (a == .vertical ? m.x : m.y).field; return f?.datum.number ?? Double(place(f?.datum, a)) }
      func height(_ s: [(Double, Double)], _ at: Double) -> Double {
        var j = 0, end = s.count
        while j < end { let m = (j + end) / 2; if s[m].0 < at { j = m + 1 } else { end = m } }
        if j == s.count { return 0 }
        if s[j].0 == at { return s[j].1 }
        if j == 0 { return 0 }
        let k = (at - s[j - 1].0) / (s[j].0 - s[j - 1].0)
        return s[j - 1].1 + (s[j].1 - s[j - 1].1) * k
      }
      let points = all.map { it in
        it.marks.compactMap { i -> (i: Int, at: Double, v: Double, how: MarkStackingMethod.Kind)? in
          let m = marks[i], at = base(m), v = (a == .vertical ? m.y : m.x).field?.datum.number ?? 0, how = m.stacking ?? .standard
          return at.isFinite && v.isFinite && how != .unstacked ? (i, at, v, how) : nil
        }
      }
      let lines = points.map { p in p.map { ($0.at, $0.v) }.sorted { $0.0 < $1.0 } }
      for n in all.indices {
        for p in points[n] {
          let below = under.reduce(0) { $0 + height($1, p.at) }
          set(p.i, a, below, below + p.v)
          if p.how == .standard { continue }
          let sum = lines.reduce(0) { $0 + abs(height($1, p.at)) }
          move(p.i, a, p.how, sum, sum)
        }
        under.append(lines[n])
      }
    }
  }
  private var seen: [Axis: [_ApxDatum: Int]] = [:]
  /// The number of a category, for areas over categories.
  private func place(_ d: _ApxDatum?, _ a: Axis) -> Int { guard let d else { return 0 }; if let i = seen[a]?[d] { return i }; let n = seen[a]?.count ?? 0; seen[a, default: [:]][d] = n; return n }
  private func value(_ i: Int, _ a: Axis) -> Double { (a == .vertical ? marks[i].y : marks[i].x).field?.datum.number ?? 0 }
  private func set(_ i: Int, _ a: Axis, _ lo: Double, _ hi: Double) { if a == .vertical { spanY[i] = Span(lo: lo, hi: hi) } else { spanX[i] = Span(lo: lo, hi: hi) } }
  private func move(_ i: Int, _ a: Axis, _ how: MarkStackingMethod.Kind, _ sum: Double, _ end: Double) {
    guard let s = a == .vertical ? spanY[i] : spanX[i] else { return }
    switch how {
    case .center: set(i, a, s.lo - end / 2, s.hi - end / 2)
    // UNDOCUMENTED: the scale is that of a hundred parts, as in the pictures.
    case .normalized: if sum > 0 { set(i, a, s.lo / sum * 100, s.hi / sum * 100) }
    default: break
    }
  }

  // MARK: Scales

  private func scale(_ axis: Axis) -> (Scale?, [AxisDrawn]) {
    let isX = axis == .horizontal, said = isX ? config.x : config.y, spans = isX ? spanX : spanY
    var values = Values(), functions: [Function] = []
    for (i, m) in marks.enumerated() {
      let s = spans[i]
      values.add(isX ? m.x : m.y, isMeasured: s != nil)
      if let s { values.numbers.append(s.lo); values.numbers.append(s.hi) }
      if m.kind == .function, let f = m.function { functions.append(f) }
    }
    for f in functions { for v in f.fields(isX) { values.add(v, isMeasured: true) } }
    var exact: [_ApxDatum]?, auto = AutomaticScaleDomain()
    switch said.domain { case .exact(let d)?: exact = d; case .automatic(let a)?: auto = a; case nil: break }
    if exact?.isEmpty == true { exact = nil }
    if values.first == nil && exact == nil { return (nil, []) }
    for f in functions { values.numbers += f.numbers(isX, x) ?? f.numbers(isX, said: isX ? said.domain : config.x.domain) }
    let unit = values.unit, numbers = values.numbers
    let first = exact?.first ?? values.categories.first ?? values.first!
    var s = Scale(kind: .category)
    if case .category = first {
      if let t = said.type, t != .category { Charts.gap("a scale of numbers for categories") }
    } else if said.type == .category {
      // Numbers as categories, by what they are called.
      Charts.gap("a scale of categories for numbers")
      s.kind = first.isDate ? .date : .number(.linear)
    } else { s.kind = first.isDate ? .date : .number(said.type.map { $0 == .date ? .linear : $0 } ?? .linear) }
    if let p = said.places { s.places = p }
    s.isReversed = auto.reversed ?? false
    if s.kind == .category {
      var d = exact ?? values.categories
      if exact == nil, let change = auto.modify { d = change(d) }
      s.set(d.compactMap { if case .category(let c) = $0 { return c }; return nil })
      // The first category of y is at the top.
      if !isX { s.isReversed.toggle() }
      return (s, axes(axis, s, unit))
    }
    if let e = exact, let a = e.first?.number, let b = e.last?.number {
      s.a = min(a, b); s.b = max(a, b); if a > b { s.isReversed.toggle() }
      if s.type == .log && !(s.a > 0) {                                               // UNDOCUMENTED: it begins at the power of ten below the data
        Charts.gap("a logarithmic scale from zero or less")
        if !(s.b > 0) { s.b = 10 }
        s.a = Model.decade(numbers.filter { $0 > 0 && $0 < s.b }.min() ?? s.b / 10, .down)
      }
      return (s, axes(axis, s, unit))
    }
    var given = numbers.filter { $0.isFinite && (s.type != .log || $0 > 0) }
    if s.kind != .date && s.type != .log && auto.includesZero != false { given.append(0) }
    if let change = auto.modify {
      let isDate = s.kind == .date, now = [given.min() ?? 0, given.max() ?? 0].map { isDate ? _ApxDatum.date($0) : .number($0) }
      given = change(now).compactMap(\.number).filter { $0.isFinite && (s.type != .log || $0 > 0) }
    }
    if given.isEmpty && s.type == .log { given = [1, 10] }                            // UNDOCUMENTED: without a value there is no other place for it
    s.a = given.min() ?? 0; s.b = given.max() ?? 1
    if s.a == s.b {                                                                   // UNDOCUMENTED: how wide a scale of one value is
      if s.kind == .date { s.a -= 43200; s.b += 43200 } else if s.type == .log { s.a /= 10; s.b *= 10 } else if s.a == 0 { s.b = 1 } else { s.a -= abs(s.a) / 2; s.b += abs(s.b) / 2 }
    }
    widen(&s, axis, unit)
    return (s, axes(axis, s, unit))
  }
  /// The power of ten at or beside a number, or the number where there is none.
  private static func decade(_ v: Double, _ r: FloatingPointRoundingRule) -> Double { let p = pow(10, (log10(v) + (r == .down ? 1e-9 : -1e-9)).rounded(r)); return p > 0 && p.isFinite ? p : v }

  private func count(_ axis: Axis) -> Int {
    // UNDOCUMENTED: how many marks an axis has: one more for every 75 points.
    let long = axis == .horizontal ? size.width : size.height
    return max(3, min(8, Int((long / 75).rounded()) + 1))
  }
  private func sets(_ axis: Axis) -> [AxisSet] { (axis == .horizontal ? config.xAxis : config.yAxis) ?? [AxisSet(values: .automatic)] }
  private func calendar(_ said: Calendar?, _ unit: DateUnit?) -> Calendar { said ?? unit?.calendar ?? environment.calendar }
  /// A scale that nobody gave an end to goes on to the marks of its axis.
  private func widen(_ s: inout Scale, _ axis: Axis, _ unit: DateUnit?) {
    let (a, b) = (s.a, s.b)
    for set in sets(axis) {
      var lo = a, hi = b
      switch set.values.kind {
      case .these(let d): let n = d.filter { $0.isDate == (s.kind == .date) }.compactMap(\.number).filter { s.type != .log || $0 > 0 }; lo = min(a, n.min() ?? a); hi = max(b, n.max() ?? b)
      case .automatic, .stride, .calendar:
        let (l, h) = (set.values.low ?? (s.kind != .date), set.values.high ?? (s.kind != .date))
        if !l && !h { continue }
        if s.kind == .date {
          let v = step(set, a, b, axis, unit).values(a, b, calendar(nil, unit), out: (l, h)); if l, let f = v.first { lo = min(lo, f) }; if h, let e = v.last { hi = max(hi, e) }
        } else if s.type == .log { if l { lo = Model.decade(a, .down) }; if h { hi = Model.decade(b, .up) } }
        else { let k = stride(set, a, b, axis); if l { lo = Steps.down(a, k) }; if h { hi = Steps.up(b, k) } }
      }
      s.a = min(s.a, lo); s.b = max(s.b, hi)
    }
  }
  private func stride(_ set: AxisSet, _ a: Double, _ b: Double, _ axis: Axis) -> Double {
    switch set.values.kind { case .stride(let s) where s > 0: return s; case .automatic(let least, let n): return Steps.nice(a, b, count: n ?? count(axis), atLeast: least ?? 0); default: return Steps.nice(a, b, count: count(axis)) }
  }
  private func step(_ set: AxisSet, _ a: Double, _ b: Double, _ axis: Axis, _ said: DateUnit?) -> CalendarStep {
    let unit = said?.component
    switch set.values.kind { case .calendar(let c, let n, _): return CalendarStep(component: c, count: max(1, n)); case .automatic(_, let n): return .nice(a, b, count: n ?? count(axis), unit: unit); default: return .nice(a, b, count: count(axis), unit: unit) }
  }
  private func axes(_ axis: Axis, _ s: Scale, _ unit: DateUnit?) -> [AxisDrawn] {
    let isX = axis == .horizontal
    if isX ? config.xHidden : config.yHidden { return [] }
    // The part of the scale that is seen has as many marks as an axis has.
    var a = s.a, b = s.b
    if config.scrolls.contains(isX ? .horizontal : .vertical), let v = (isX ? config.xScroll : config.yScroll).visible, v < b - a { b = a + v }
    return sets(axis).map { set in
      var d: TickValues, digits = 0, by: CalendarStep?
      switch (set.values.kind, s.kind) {
      case (.these(let v), _): d = .list(v.filter { s.band($0).map { $0.0 >= -1e-9 && $0.1 <= 1 + 1e-9 } ?? false })
        if s.kind == .date { by = v.count > 1 ? CalendarStep.nice(s.a, s.b, count: v.count, unit: nil) : step(set, a, b, axis, unit) }
        digits = v.compactMap(\.number).map(Steps.digits).max() ?? 0
      case (_, .category): d = .list(s.categories.map { .category($0) })
      case (let k, .date):
        by = step(set, a, b, axis, unit)
        var c: Calendar?
        if case .calendar(_, _, let own) = k { c = own }
        while (s.b - s.a).isFinite, by!.isTooMany(s.a, s.b) { by!.count *= 10; Charts.gap("an axis with more than a million dates") }
        d = .dates(by!.values(s.a, s.b, calendar(c, unit)))
      default:
        if s.type == .log, case .automatic = set.values.kind {
          let i = Int(ceil(log10(s.a) - 1e-9)), j = Int(floor(log10(s.b) + 1e-9)), every = max(1, (j - i) / max(1, count(axis)))
          var v = i <= j ? Swift.stride(from: i, through: j, by: every).map { pow(10, Double($0)) } : []
          if j - i < 2 { v = (i - 1 ... max(i, j)).flatMap { e in [1, 2, 5].map { $0 * pow(10, Double(e)) } }.filter { $0 >= s.a * 0.999 && $0 <= s.b * 1.001 } }
          d = .list(v.map { .number($0) }); digits = v.map(Steps.digits).max() ?? 0
        } else { let k = stride(set, a, b, axis), g = Grid(k), r = g.range(s.a, s.b); d = .steps(g, first: r.first, count: r.count); digits = Steps.digits(k) }
      }
      var p = set.position
      if p == .automatic || isX != (p == .top || p == .bottom) { p = isX ? .bottom : s.kind == .category ? .leading : .trailing }
      var axis = AxisDrawn(set: set, position: p, digits: digits, step: by, values: d, isX: isX, calendar: calendar(nil, unit), unit: unit.map { CalendarStep(component: $0.component, count: 1) })
      // With very many the first, the last and the one with the longest name say how much room the labels take.
      let longest = axis.isLong && s.kind == .category ? s.categories.indices.max { s.categories[$0].count < s.categories[$1].count } : nil
      let first = !axis.isLong ? Array(0 ..< d.count) : Set([0, d.count - 1, longest ?? 0]).sorted()
      axis.ticks = first.map { ($0, tick($0, axis, s)) }
      return axis
    }
  }
  private func tick(_ i: Int, _ a: AxisDrawn, _ s: Scale) -> TickDrawn {
    let d = a.values[i], n = a.values.count, v = AxisValue(index: i, count: n, datum: d), band = s.band(d) ?? (0, 0)
    // Where the stretch that a centered label is in the middle of ends.
    var next = i + 1 < n ? s.band(a.values[i + 1])?.0 : nil
    if next == nil, case .date(let t) = d, let c = a.step ?? a.unit {
      next = a.calendar.date(byAdding: c.component == .quarter ? .month : c.component, value: c.component == .quarter ? 3 * c.count : c.count, to: Date(timeIntervalSinceReferenceDate: t)).flatMap { s.fraction($0.timeIntervalSinceReferenceDate) }
    } else if next == nil, i > 0, s.kind != .category, let before = s.band(a.values[i - 1]) { next = 2 * band.0 - before.0 }
    return (Tick(datum: d, lo: band.0, hi: band.1, next: next, value: v), a.set.marks.map { $0(v) } ?? Model.usual(a.isX, a.set))
  }
  private var near: [String: [TickDrawn]] = [:]
  /// The marks of an axis that are seen in a plot, and some on both sides of it.
  func ticks(_ n: Int, isX: Bool, _ d: Drawing) -> [TickDrawn] {
    let a = isX ? xAxis[n] : yAxis[n]
    guard a.isLong, let r = isX ? d.x : d.y else { return a.ticks.map(\.tick) }
    let long = isX ? d.size.width : d.size.height, p = r.fraction(0), q = r.fraction(long), half = abs(q - p) / 2
    guard long >= 1, half > 0, half.isFinite else { return a.ticks.map(\.tick) }
    // By halves of what is seen: a scroll changes them only now and then.
    let at = (min(p, q) / half).rounded(.down), key = "\(n) \(isX) \(at) \(half)"
    if let t = near[key] { return t }
    let from = (at - 1) * half, to = (at + 4) * half
    var all = a.values.between(from ... to, r.scale)
    // UNDOCUMENTED: lines that are less than a point apart cannot be told apart.
    let points = max(1, Double(long) * (min(1, to) - max(0, from)) / (2 * half)), every = Int((Double(all.count) / points).rounded(.up))
    if every > 1 { all = all.filter { $0 % every == 0 } }
    let made = Dictionary(uniqueKeysWithValues: a.ticks.map { ($0.index, $0.tick) })
    let t = Set(all).union(made.keys).sorted().map { made[$0] ?? tick($0, a, r.scale) }
    if near.count > 7 { near = [:] }
    near[key] = t
    return t
  }
  private static func usual(_ isX: Bool, _ set: AxisSet) -> [AxisPart] {
    let label = AxisPart(kind: .label(AxisLabel(format: set.format)))
    return (isX ? [AxisPart(kind: .grid, stroke: set.stroke), AxisPart(kind: .tick(.automatic), stroke: set.stroke)] : [AxisPart(kind: .grid, stroke: set.stroke)]) + [label]
  }
  private func gap(_ a: Axis, _ s: Scale?) -> Double {
    guard let s, s.kind != .category else { return 0 }
    let v = Set(marks.compactMap { m -> Double? in if (m.kind == .bar || m.kind == .rectangle), case .at(let f) = a == .horizontal ? m.x : m.y, f.end == nil { return s.fraction(f.datum) }; return nil }).sorted()
    return zip(v, v.dropFirst()).map { $1 - $0 }.min() ?? 0
  }

  // MARK: Places

  private func spot(_ i: Int) -> Spot {
    let m = marks[i]
    if m.kind == .sector { let a = angles[i]!, t = max(total, 1e-300); return Spot(at: SIMD4(a.lo / t, a.hi / t, 0, 0)) }
    if m.kind == .function { return Spot() }
    var s = Spot()
    func side(_ p: Place, _ scale: Scale?, _ span: Span?, _ d: MarkDimension, _ axis: Axis) -> (Side, Double, Double)? {
      if let span { guard let scale, let a = scale.fraction(scale.type == .log && span.lo <= 0 ? scale.a : span.lo), let b = scale.fraction(span.hi) else { return nil }; return (.span, a, b) }
      switch p {
      case .points(let a, let b): return (.points(a, b), 0, 1)
      case .point(let c): return (.middle(c), 0.5, 0.5)
      case .between(let a, let b): guard let scale, let p = scale.band(a), let q = scale.band(b) else { return nil }; return (.span, a.datum.isCategory ? min(p.0, q.0) : p.0, a.datum.isCategory ? max(p.1, q.1) : q.1)
      case .at(let f):
        guard let scale, let b = scale.band(f) else { return nil }
        // UNDOCUMENTED: bins have a line between them; what stands for one value without a step is 8 points wide, or less if it has to be.
        let automatic: MarkDimension = b.0 == b.1 ? .fixed(8) : f.end != nil && f.unit == nil ? (m.kind == .bar ? .inset(0.5) : .ratio(1)) : m.kind == .rectangle ? .ratio(1) : .ratio(0.7)
        var part = 0, of = 1, span = MarkDimension.automatic
        for p in m.look.position where (p.axis ?? beside(m)) == axis { let all = besides(p.value); if let n = all[p.value.datum] { part = part * all.count + n; of *= all.count; span = p.span } }
        return (.band(d, automatic: automatic, part: part, of: of, span: span), b.0, b.1)
      }
    }
    guard let a = side(m.x, x, spanX[i], m.width, .horizontal), let b = side(m.y, y, spanY[i], m.height, .vertical) else { s.isGood = false; return s }
    s.xSide = a.0; s.ySide = b.0; s.at = SIMD4(a.1, a.2, b.1, b.2)
    return s
  }
  /// The direction in which `position(by:)` puts marks beside each other: that of the categories or units, or else x.
  private func beside(_ m: Mark) -> Axis {
    if let a = Model.measured(m) { return a == .vertical ? .horizontal : .vertical }
    if case .at(let f) = m.x, f.datum.isCategory || f.end != nil { return .horizontal }
    if case .at(let f) = m.y, f.datum.isCategory || f.end != nil { return .vertical }
    return .horizontal
  }
  private var groupsBeside: [_ApxDatum: Int]?
  private func besides(_ f: Field) -> [_ApxDatum: Int] {
    if let g = groupsBeside { return g }
    var g: [_ApxDatum: Int] = [:]
    for m in marks { for p in m.look.position where g[p.value.datum] == nil { g[p.value.datum] = g.count } }
    groupsBeside = g; return g
  }

  // MARK: Colors, symbols, lines and sizes

  /// The color of a number.
  private(set) var mixed: ((_ApxDatum) -> Color?)?
  /// UNDOCUMENTED after the third.
  static let palette: [Color] = [.blue, .green, .orange, .purple, .red, .cyan, .yellow, .pink, .indigo, .mint, .brown, .teal]
  static let shapes: [BasicChartSymbolShape] = [.circle, .square, .triangle, .diamond, .pentagon, .plus, .cross, .asterisk]
  static let dashes: [[CGFloat]] = [[], [6, 4], [2, 3], [8, 3, 2, 3], [12, 4], [8, 3, 2, 3, 2, 3]]
  private func visuals() {
    let e = environment
    colors = visual(config.colors, { if case .by(let f)? = $0.paint { return f.datum }; return nil }, usual: Model.palette.map { AnyShapeStyle($0) },
                    numbers: [AnyShapeStyle(Color(red: 0.8, green: 0.9, blue: 1)), AnyShapeStyle(Color.blue)], mix: nil)
    if colors?.scale != nil, let c = colors, let f = Model.blend(c, config.colors, e) { mixed = f; colors!.map = { f($0).map { AnyShapeStyle($0) } } }
    lines = visual(config.lines, { if case .by(let f)? = $0.line { return f.datum }; return nil }, usual: Model.dashes.map { StrokeStyle(lineWidth: 2, dash: $0) }, numbers: nil, mix: nil)
    symbols = visual(config.symbols, { if case .by(let f)? = $0.symbol { return f.datum }; return nil }, usual: Model.shapes.map { AnyChartSymbolShape($0) }, numbers: nil, mix: nil)
    sizes = visual(config.sizes, { if case .by(let f)? = $0.size { return f.datum }; return nil }, usual: [30, 60, 90, 120, 150, 180], numbers: [10, 200], mix: { $0 + ($1 - $0) * CGFloat($2) })   // UNDOCUMENTED
  }
  private func visual<V>(_ said: VisualSaid<V>, _ by: (Look) -> _ApxDatum?, usual: [V], numbers: [V]?, mix: ((V, V, Double) -> V)?) -> VisualScale<V>? {
    var d: [_ApxDatum] = [], seen: Set<_ApxDatum> = []
    for m in marks { if let v = by(m.look), seen.insert(v).inserted { d.append(v) } }
    if d.isEmpty && said.map == nil && said.mapped == nil { return nil }
    var exact: [_ApxDatum]?, auto = AutomaticScaleDomain()
    switch said.domain { case .exact(let e)?: exact = e; case .automatic(let a)?: auto = a; case nil: break }
    if let m = said.mapped { exact = m }
    if let e = exact, e.first?.isCategory ?? true || said.mapped != nil { d = e } else if let change = auto.modify { d = change(d) }
    if auto.reversed == true { d.reverse() }
    var v = VisualScale(values: d, range: said.range ?? usual, map: said.map, mix: mix)
    for (i, x) in d.enumerated() where v.index[x] == nil { v.index[x] = i }
    if said.map == nil, let first = d.first, !first.isCategory, let numbers, said.type != .category {
      var s = Scale(kind: first.isDate ? .date : .number(said.type ?? .linear))
      // On a logarithmic scale only what is greater than zero has a place.
      func usable(_ v: [_ApxDatum]) -> [Double] { v.compactMap(\.number).filter { $0.isFinite && (s.type != .log || $0 > 0) } }
      var all = usable(exact ?? d)
      if let e = exact, s.type == .log, all.count < e.count { Charts.gap("a logarithmic scale from zero or less"); let top = all.max() ?? .infinity; all += usable(d).filter { $0 < top } }
      if all.isEmpty && s.type == .log { all = [1, 10] }
      s.a = all.min() ?? 0; s.b = all.max() ?? 1
      if exact == nil, !first.isDate, s.type != .log, auto.includesZero != false { s.a = min(0, s.a); s.b = max(0, s.b) }
      if let e = exact?.compactMap(\.number), let f = e.first, let l = e.last { s.isReversed = f > l }
      if auto.reversed == true { s.isReversed = true }
      if s.a == s.b { s.b = s.a + 1 }
      v.scale = s; v.range = said.range ?? numbers
    }
    return v
  }
  /// Colors between colors. What is a style and not a color cannot be mixed: the nearest one is taken.
  private static func blend(_ c: VisualScale<AnyShapeStyle>, _ said: VisualSaid<AnyShapeStyle>, _ e: EnvironmentValues) -> ((_ApxDatum) -> Color?)? {
    let known: [Color] = said.range == nil ? [Color(red: 0.8, green: 0.9, blue: 1), .blue] : said.colors ?? []
    guard known.count > 1, let s = c.scale else { return nil }
    let r = known.map { $0.resolve(in: e) }
    return { d in
      guard let f = s.fraction(d) else { return nil }
      let at = max(0, min(1, f)) * Double(r.count - 1), i = min(r.count - 2, Int(at)), k = Float(at - Double(i)), a = r[i], b = r[i + 1]
      return Color(.sRGB, red: Double(a.red + (b.red - a.red) * k), green: Double(a.green + (b.green - a.green) * k), blue: Double(a.blue + (b.blue - a.blue) * k), opacity: Double(a.opacity + (b.opacity - a.opacity) * k))
    }
  }
  func style(_ l: Look) -> AnyShapeStyle {
    switch l.paint { case .style(let s, _)?: return s; case .by(let f)?: return colors?(f.datum) ?? AnyShapeStyle(.tint); case nil: return AnyShapeStyle(.tint) }
  }
  func stroke(_ l: Look) -> StrokeStyle {
    switch l.line { case .style(let s)?: return s; case .by(let f)?: return lines?(f.datum) ?? StrokeStyle(lineWidth: 2); case nil: return StrokeStyle(lineWidth: 2) }
  }
  func shape(_ l: Look) -> AnyChartSymbolShape? {
    switch l.symbol { case .shape(let s)?: return s; case .by(let f)?: return symbols?(f.datum); default: return nil }
  }
  /// UNDOCUMENTED: a symbol without a size has the area of a circle that is 8 points wide.
  func area(_ l: Look) -> CGFloat { if case .area(let a)? = l.size { return a }; if case .by(let f)? = l.size { return sizes?(f.datum) ?? 50 }; return 50 }

  // MARK: Words

  func text(_ d: _ApxDatum, _ a: AxisDrawn? = nil) -> String {
    switch d {
    case .category(let s): return s
    case .number(let n):
      if let a, n != 0 { return n.formatted(.number.precision(.fractionLength(a.digits)).locale(locale)) }
      return n.formatted(.number.locale(locale))
    case .date(let t):
      let at = Date(timeIntervalSinceReferenceDate: t)
      var f = Date.FormatStyle(locale: locale, calendar: environment.calendar, timeZone: environment.timeZone)
      switch a?.step?.component {
      case .second?, .nanosecond?: f = f.hour().minute().second()
      case .minute?: f = f.hour().minute()
      case .hour?: f = f.hour()
      case .day?, .weekday?, .weekOfYear?, .weekOfMonth?: f = f.month(.abbreviated).day()
      case .month?, .quarter?: f = f.month(.abbreviated)
      case .year?, .era?, .yearForWeekOfYear?: f = f.year()
      default: f = f.year().month(.abbreviated).day()
      }
      return f.format(at)
    }
  }
  /// What is read out for a mark. UNDOCUMENTED: the value of x is the label, the others are the value.
  func words(_ i: Int) -> (String, String) {
    let m = marks[i], e = environment
    func said(_ f: Field) -> String {
      var s = text(f.datum)
      if let u = f.unit, case .date(let t) = f.datum { s = text(f.datum, AxisDrawn(set: AxisSet(values: .automatic), position: .bottom, step: CalendarStep(component: u.component, count: 1))); _ = t }
      else if let end = f.end { s += " \u{2013} " + text(end) }
      return s
    }
    func whole(_ p: Place) -> [String] { p.fields.map { let l = $0.label._apxString(in: e); return l.isEmpty ? said($0) : "\(l): \(said($0))" } }
    var parts: [String] = []
    if let a = m.angle { parts.append(whole(.at(a))[0]) }
    // What is measured is the value, the other direction the label: with bars that lie that is y.
    let lies = Model.measured(m) == .horizontal && !m.y.fields.isEmpty
    parts += whole(lies ? m.x : m.y)
    for f in [by(m.look.paint), m.series].compactMap({ $0 }) { let s = whole(.at(f))[0]; if !parts.contains(s) { parts.append(s) } }
    let x = (lies ? m.y : m.x).fields.map(said).joined(separator: " \u{2013} ")
    let label = m.look.label?._apxString(in: e) ?? (x.isEmpty ? parts.first ?? "" : x)
    if m.look.label == nil && x.isEmpty && !parts.isEmpty { parts.removeFirst() }
    return (label, m.look.value?._apxString(in: e) ?? parts.joined(separator: ", "))
  }
  private func by(_ p: Paint?) -> Field? { if case .by(let f)? = p { return f }; return nil }
}
extension Model {
  /// How many times as long as what is seen the plot is. UNDOCUMENTED: without a visible length half of it is seen.
  var zoom: (CGFloat, CGFloat) {
    func one(_ a: Axis.Set, _ said: Config.ScrollSaid, _ s: Scale?) -> CGFloat {
      guard config.scrolls.contains(a), let s else { return 1 }
      let all = s.kind == .category ? Double(s.categories.count) : s.b - s.a
      guard let v = said.visible, v > 0 else { return 2 }
      return max(1, all / v)
    }
    return (one(.horizontal, config.xScroll, x), one(.vertical, config.yScroll, y))
  }
}

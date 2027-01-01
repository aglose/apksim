// The marks in a plot that has a size, and how they are painted.
import CoreGraphics
import Foundation
import SwiftUI

/// Where the marks are, for an animation: between two charts every mark goes from its old place to the new one.
/// UNDOCUMENTED: a mark that was not there before is at its place at once, and one that is gone is gone.
struct Places: VectorArithmetic {
  var at: [Int: SIMD4<Double>] = [:], isChange = false
  static var zero: Places { Places(isChange: true) }
  static func + (a: Places, b: Places) -> Places {
    if a.isChange && !b.isChange { return b + a }
    var r = a
    for (k, v) in b.at { if let o = r.at[k] { r.at[k] = o + v } else if a.isChange { r.at[k] = v } }
    return r
  }
  static func - (a: Places, b: Places) -> Places {
    var r = a
    if !a.isChange && !b.isChange {  // what has changed
      r = .zero
      for (k, v) in a.at { if let o = b.at[k], o != v { r.at[k] = v - o } }
      return r
    }
    for (k, v) in b.at { if let o = r.at[k] { r.at[k] = o - v } else if a.isChange { r.at[k] = SIMD4<Double>() - v } }
    return r
  }
  mutating func scale(by k: Double) { for i in at.keys { at[i]! *= k } }
  var magnitudeSquared: Double { at.values.reduce(0) { $0 + ($1 * $1).sum() } }
}

@MainActor struct Drawing {
  let model: Model, x: Ruler?, y: Ruler?, size: CGSize, isTurned: Bool
  /// What an animation shows now instead of the places of the model.
  var places: Places? = nil

  init(_ m: Model, _ size: CGSize, scroll: CGPoint = .zero, room: Room? = nil) {
    let turned = m.environment.layoutDirection == .rightToLeft, (kx, ky) = m.zoom, room = room ?? m.room(size)
    model = m; self.size = size; isTurned = turned
    x = m.x.map { Ruler(scale: $0.with(room.x), length: size.width * kx, flips: turned, scroll: scroll.x) }
    y = m.y.map { Ruler(scale: $0.with(room.y), length: size.height * ky, flips: true, scroll: scroll.y) }
  }
  func spot(_ i: Int) -> SIMD4<Double> { places?.at[model.marks[i].id] ?? model.spots[i].at }

  /// From where to where a mark goes in one direction, from the smaller to the larger place.
  func range(_ i: Int, _ axis: Axis) -> (CGFloat, CGFloat)? {
    let s = model.spots[i], v = spot(i), isX = axis == .horizontal, long = isX ? size.width : size.height
    guard s.isGood else { return nil }
    let shift = model.marks[i].look.shift, before = isX ? (isTurned ? -shift.x1 : shift.x0) : shift.y0, after = isX ? (isTurned ? -shift.x0 : shift.x1) : shift.y1
    var a: CGFloat, b: CGFloat
    switch isX ? s.xSide : s.ySide {
    case .points(let p, let q): a = p ?? 0; b = q ?? long; if isX && isTurned { (a, b) = (long - b, long - a) }
    case .middle(let c): a = c ?? long / 2; if isX && isTurned { a = long - a }; b = a
    case .span:
      guard let r = isX ? x : y else { return nil }
      a = r.at(isX ? v.x : v.z); b = r.at(isX ? v.y : v.w)
      if a > b { swap(&a, &b) }
    case .band(let d, let automatic, let part, let of, let span):
      guard let r = isX ? x : y else { return nil }
      let lo = isX ? v.x : v.z, hi = isX ? v.y : v.w, isPoint = lo == hi
      let step = r.size(isPoint ? (isX ? model.gapX : model.gapY) : hi - lo)
      var c = (r.at(lo) + r.at(hi)) / 2, w: CGFloat
      func dimension(_ d: MarkDimension) -> CGFloat {
        if isPoint && d.kind == .automatic { return step > 0 ? min(automatic.value, step * 0.7) : automatic.value }
        return d.of(step, automatic: automatic)
      }
      if of > 1 {
        let all = dimension(span), one = all / CGFloat(of), k = CGFloat(isX && isTurned ? of - 1 - part : part)
        c += -all / 2 + one * (k + 0.5)
        // UNDOCUMENTED: marks beside each other have a point between them.
        w = d.kind == .automatic ? max(1, one - 1) : d.of(one, automatic: automatic)
      } else { w = dimension(d) }
      a = c - w / 2; b = c + w / 2
    }
    return (a + before, b + after)
  }
  func rect(_ i: Int) -> CGRect? {
    guard let (a, b) = range(i, .horizontal), let (c, d) = range(i, .vertical) else { return nil }
    return CGRect(x: min(a, b), y: min(c, d), width: abs(b - a), height: abs(d - c))
  }
  func middle(_ i: Int) -> CGPoint? { rect(i).map { CGPoint(x: $0.midX, y: $0.midY) } }
  /// Where a value of an area begins and ends in the direction that it is measured in, with the middle of the other one.
  private func ends(_ i: Int, _ axis: Axis) -> (at: CGPoint, base: CGPoint)? {
    let v = spot(i)
    guard let m = middle(i), let r = axis == .vertical ? y : x else { return nil }
    let shift = model.marks[i].look.shift
    if axis == .vertical { return (CGPoint(x: m.x, y: r.at(v.w) + shift.y0), CGPoint(x: m.x, y: r.at(v.z) + shift.y1)) }
    return (CGPoint(x: r.at(v.y) + shift.x1, y: m.y), CGPoint(x: r.at(v.x) + shift.x0, y: m.y))
  }
  func isAcross(_ i: Int) -> Bool { if case .span = model.spots[i].xSide { return Model.measured(model.marks[i]) != .vertical }; return false }

  /// The middle of the ring at half of a sector's angle.
  func center(ofSector i: Int) -> CGPoint {
    let m = model.marks[i], v = spot(i), all = min(size.width, size.height) / 2, t = (v.x + v.y) * .pi
    let ro = max(0, m.outer.kind == .inset ? all - m.outer.value : m.outer.of(all, automatic: .automatic))
    let ri = min(ro, max(0, m.inner.kind == .automatic ? 0 : m.inner.kind == .inset ? ro - m.inner.value : m.inner.of(ro, automatic: .automatic)))
    // In a slice the half of the radius is narrow: two thirds have about as much on both sides.
    let r = ri > 0 ? (ro + ri) / 2 : ro * 2 / 3
    return CGPoint(x: size.width / 2 + r * CGFloat(sin(t)), y: size.height / 2 - r * CGFloat(cos(t)))
  }
  /// What a mark covers, as its annotations and its clip shape see it. A value of a line is a point.
  func bounds(_ i: Int) -> CGRect? {
    let m = model.marks[i]
    switch m.kind {
    case .sector: return sector(i)?.boundingRect
    case .function: return CGRect(origin: .zero, size: size)
    case .point:
      guard let c = middle(i) else { return nil }
      return symbolPath(i, c)?.boundingRect ?? CGRect(origin: c, size: .zero)
    case .area: return ends(i, isAcross(i) ? .horizontal : .vertical).map { CGRect(x: min($0.at.x, $0.base.x), y: min($0.at.y, $0.base.y), width: abs($0.at.x - $0.base.x), height: abs($0.at.y - $0.base.y)) }
    case .line, .rule:
      guard var r = rect(i) else { return nil }
      if case .band = model.spots[i].xSide { r = CGRect(x: r.midX, y: r.minY, width: 0, height: r.height) }
      if case .band = model.spots[i].ySide { r = CGRect(x: r.minX, y: r.midY, width: r.width, height: 0) }
      return r
    default: return rect(i)
    }
  }

  // MARK: Paths

  private func curve(_ it: Item) -> Path {
    let p = it.marks.compactMap(middle)
    return Path { q in if let f = p.first { q.move(to: f); q.follow(pieces(p, it.look.interpolation ?? .linear)) } }
  }
  private func area(_ it: Item) -> Path {
    let across = isAcross(it.marks[0]), e = it.marks.compactMap { ends($0, across ? .horizontal : .vertical) }, m = it.look.interpolation ?? .linear
    return Path { q in
      guard let f = e.first, let l = e.last else { return }
      q.move(to: f.at); q.follow(pieces(e.map(\.at), m, turned: across)); q.addLine(to: l.base)
      q.follow(pieces(e.map(\.base), m, turned: across).reversed().map(\.back)); q.closeSubpath()
    }
  }
  private func function(_ m: Mark) -> Path {
    guard let f = m.function, let x, let y else { return Path() }
    func p(_ a: Double, _ b: Double) -> CGPoint? { guard let u = x.scale.fraction(a), let v = y.scale.fraction(b) else { return nil }; return CGPoint(x: x.at(u), y: max(-1e4, min(1e4, y.at(v)))) }
    return Path { q in
      for part in f.points(x.scale) {
        let top = part.compactMap { p($0.0, $0.1) }
        guard top.count > 1 else { continue }
        q.addLines(top)
        if m.isFilled { for b in part.reversed().compactMap({ p($0.0, $0.2) }) { q.addLine(to: b) }; q.closeSubpath() }
      }
    }
  }
  /// The angle is 0 at the top and goes clockwise, also where people write from right to left.
  func sector(_ i: Int) -> Path? {
    let m = model.marks[i], v = spot(i), all = min(size.width, size.height) / 2, center = CGPoint(x: size.width / 2, y: size.height / 2)
    let ro = max(0, m.outer.kind == .inset ? all - m.outer.value : m.outer.of(all, automatic: .automatic))
    let ri = min(ro, max(0, m.inner.kind == .automatic ? 0 : m.inner.kind == .inset ? ro - m.inner.value : m.inner.of(ro, automatic: .automatic)))
    let a = v.x * 2 * .pi, b = v.y * 2 * .pi, half = (b - a) / 2, gap = Double(m.inset)
    guard ro > 0, b > a else { return nil }
    if b - a > 2 * .pi - 1e-9 {
      return Path { p in p.addEllipse(in: CGRect(x: center.x - ro, y: center.y - ro, width: 2 * ro, height: 2 * ro)); if ri > 0 { p.addArc(center: center, radius: ri, startAngle: .zero, endAngle: .degrees(360), clockwise: true) } }
    }
    func at(_ r: CGFloat, _ t: Double) -> CGPoint { CGPoint(x: center.x + r * CGFloat(sin(t)), y: center.y - r * CGFloat(cos(t))) }
    func trim(_ r: CGFloat) -> Double { gap <= 0 ? 0 : Double(r) <= gap ? half : asin(gap / Double(r)) }
    let to = trim(ro), ti = ri > 0 ? trim(ri) : half
    guard to < half else { return nil }
    func angle(_ t: Double) -> Angle { .radians(t - .pi / 2) }
    // UNDOCUMENTED: a corner is cut by a curve as long as the radius, at most half of the side.
    let c = model.marks[i].look.corner.map { min($0.radius, (ro - ri) / 2, ro * CGFloat(half - to) * 0.98) } ?? 0, wo = Double(c / ro)
    let apex = gap > 0 && half < .pi / 2 ? min(ro, CGFloat(gap / sin(half))) : CGFloat(gap)
    return Path { p in
      let i0 = ti < half ? at(ri, a + ti) : at(apex, a + half), i1 = ti < half ? at(ri, b - ti) : i0
      let o0 = at(ro, a + to), o1 = at(ro, b - to)
      func toward(_ p: CGPoint, _ q: CGPoint, _ d: CGFloat) -> CGPoint { let l = hypot(q.x - p.x, q.y - p.y); return l < 1e-6 ? p : CGPoint(x: p.x + (q.x - p.x) * min(1, d / l), y: p.y + (q.y - p.y) * min(1, d / l)) }
      let k = ti < half ? min(c, ri * CGFloat(half - ti) * 0.98) : 0, wi = ri > 0 ? Double(k / ri) : 0
      p.move(to: toward(i0, o0, k)); p.addLine(to: toward(o0, i0, c))
      if c > 0 { p.addQuadCurve(to: at(ro, a + to + wo), control: o0) }
      p.addArc(center: center, radius: ro, startAngle: angle(a + to + wo), endAngle: angle(b - to - wo), clockwise: false)
      if c > 0 { p.addQuadCurve(to: toward(o1, i1, c), control: o1) }
      p.addLine(to: toward(i1, o1, k))
      if ti < half {
        if k > 0 { p.addQuadCurve(to: at(ri, b - ti - wi), control: i1) }
        p.addArc(center: center, radius: ri, startAngle: angle(b - ti - wi), endAngle: angle(a + ti + wi), clockwise: true)
        if k > 0 { p.addQuadCurve(to: toward(i0, o0, k), control: i0) }
      }
      p.closeSubpath()
    }
  }
  private func bar(_ i: Int) -> Path? {
    guard let r = rect(i) else { return nil }
    let m = model.marks[i]
    if let c = m.look.corner { let k = min(c.radius, r.width / 2, r.height / 2); return Path(roundedRect: r, cornerRadius: k, style: c.style) }
    if m.kind != .bar { return Path(r) }
    // UNDOCUMENTED, from the pictures: the corners at the end of a bar are a little round, those of an interval all four.
    let k = min(2, r.width / 4, r.height / 4)
    guard let a = Model.measured(m) else { return Path(roundedRect: r, cornerRadius: k) }
    if !model.ends.contains(i) { return Path(r) }
    let v = spot(i), up = (a == .vertical ? v.w >= v.z : v.y >= v.x)
    var e = RectangleCornerRadii()
    if a == .vertical { if up != (model.y?.isReversed ?? false) { e.topLeading = k; e.topTrailing = k } else { e.bottomLeading = k; e.bottomTrailing = k } }
    else if up != ((model.x?.isReversed ?? false) != isTurned) { e.topTrailing = k; e.bottomTrailing = k } else { e.topLeading = k; e.bottomLeading = k }
    return Path(roundedRect: r, cornerRadii: e)
  }
  private func symbolPath(_ i: Int, _ c: CGPoint) -> Path? {
    let l = model.marks[i].look
    if case .view? = l.symbol { return nil }
    let s = model.shape(l) ?? AnyChartSymbolShape(BasicChartSymbolShape(kind: .circle))
    if case .size(let z)? = l.size { return s.path(in: CGRect(x: c.x - z.width / 2, y: c.y - z.height / 2, width: z.width, height: z.height)) }
    return s.path(at: c, area: model.area(l))
  }

  // MARK: Painting

  func paint(_ g: GraphicsContext) {
    let order = model.items.indices.sorted { (model.items[$0].look.z, $0) < (model.items[$1].look.z, $1) }
    paint(order.map { model.items[$0] }, 0, g)
  }
  private func layers(_ l: Look) -> [Int] { l.groups.filter { if case .annotation = model.groups[$0].kind { return false }; return true } }
  private func paint(_ items: [Item], _ depth: Int, _ g: GraphicsContext) {
    var i = 0
    while i < items.count {
      let of = layers(items[i].look)
      guard depth < of.count else { one(items[i], g); i += 1; continue }
      var j = i + 1
      while j < items.count, case let o = layers(items[j].look), depth < o.count, o[depth] == of[depth] { j += 1 }
      let part = Array(items[i ..< j])
      var c = g
      switch model.groups[of[depth]].kind {
      case .clip(let s, let f):
        // The shape fills the frame of each mark; that of a line or an area is all of it.
        for it in part {
          var c = g
          let r = it.marks.compactMap(bounds).reduce(CGRect.null) { $0.union($1) }
          if !r.isNull { c.clip(to: s.path(in: r), style: f) }
          paint([it], depth + 1, c)
        }
      case .blur(let r): c.addFilter(.blur(radius: r)); c.drawLayer { paint(part, depth + 1, $0) }
      case .shadow(let k, let r, let x, let y): c.addFilter(.shadow(color: k, radius: r, x: x, y: y)); c.drawLayer { paint(part, depth + 1, $0) }
      case .mask(_):
        if let m = model.masks[of[depth]] { var d = Drawing(m, size); d.scrolled(as: self); c.clipToLayer { d.paint($0) } }
        c.drawLayer { paint(part, depth + 1, $0) }
      case .fade(let o): c.opacity *= o; c.drawLayer { paint(part, depth + 1, $0) }
      case .layer: c.drawLayer { paint(part, depth + 1, $0) }
      case .annotation: break
      }
      i = j
    }
  }
  private mutating func scrolled(as o: Drawing) { self = Drawing(model, size, scroll: CGPoint(x: o.x?.scroll ?? 0, y: o.y?.scroll ?? 0)) }

  private func one(_ it: Item, _ g: GraphicsContext) {
    var g = g
    let i = it.marks[0], m = model.marks[i], l = it.look, style = model.style(l)
    if l.opacity < 1 { g.opacity *= l.opacity }
    func fill(_ p: Path) {
      if l.isAligned { var c = g; c.clip(to: p); c.fill(Path(CGRect(origin: .zero, size: size)), with: .style(style)) } else { g.fill(p, with: .style(style)) }
    }
    func stroke(_ p: Path, _ s: StrokeStyle) { if l.isAligned { fill(p.strokedPath(s)) } else { g.stroke(p, with: .style(style), style: s) } }
    switch m.kind {
    case .bar, .rectangle: if let p = bar(i) { fill(p) }
    case .sector: if let p = sector(i) { fill(p) }
    case .area: fill(area(it))
    case .function: let p = function(m); if m.isFilled { fill(p) } else { stroke(p, line(l)) }
    case .rule: if let r = bounds(i) { stroke(Path { $0.move(to: CGPoint(x: r.minX, y: r.minY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.maxY)) }, line(l, round: false)) }
    case .line:
      stroke(curve(it), line(l))
      if l.symbol != nil { for i in it.marks { symbol(i, g) } }
    case .point: symbol(i, g)
    }
  }
  private func line(_ l: Look, round: Bool = true) -> StrokeStyle {
    var s = model.stroke(l)
    if l.line == nil && round { s.lineCap = .round; s.lineJoin = .round }
    return s
  }
  private func symbol(_ i: Int, _ g: GraphicsContext) {
    guard let c = middle(i) else { return }
    if case .view? = model.marks[i].look.symbol { if let s = g.resolveSymbol(id: i) { g.draw(s, at: c) }; return }
    if let p = symbolPath(i, c) { g.fill(p, with: .style(model.style(model.marks[i].look))) }
  }
}

/// How far the drawing goes over the edges of the plot: half a symbol at the end of a line is still seen.
let over: CGFloat = 24

struct MarkCanvas: View, Animatable {
  let model: Model, size: CGSize, scroll: CGPoint
  var places: Places
  var animatableData: Places { get { places } set { places = newValue } }
  init(_ m: Model, _ size: CGSize, _ scroll: CGPoint) {
    model = m; self.size = size; self.scroll = scroll
    places = Places(at: Dictionary(m.marks.indices.map { (m.marks[$0].id, m.spots[$0].at) }, uniquingKeysWith: { a, _ in a }))
  }
  var body: some View {
    var d = Drawing(model, size, scroll: scroll)
    d.places = places
    let views = model.marks.indices.compactMap { i -> (id: Int, view: AnyView)? in if case .view(let v)? = model.marks[i].look.symbol { return (i, v) }; return nil }
    let isCut = !model.config.scrolls.isEmpty
    return Canvas { [d] g, _ in
      var g = g
      g.translateBy(x: over, y: over)
      if isCut { g.clip(to: Path(CGRect(origin: .zero, size: d.size))) }
      MainActor.assumeIsolated { d.paint(g) }
    } symbols: { ForEach(views, id: \.id) { v in v.view.foregroundStyle(model.style(model.marks[v.id].look)).tag(v.id) } }
    .padding(-over).allowsHitTesting(false)
  }
}

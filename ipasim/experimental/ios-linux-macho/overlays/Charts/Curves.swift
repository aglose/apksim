// The ways from point to point of a line, and the shapes of the symbols.
import CoreGraphics
import Foundation
import SwiftUI

// As an array of all of them lies in our CheckCharts from Xcode 26.3 and 27.2: a number and a byte. `cardinal` 0.0 and 0, `catmullRom` 0.5 and 1,
// the steps 0.0, 0.5 and 1.0 (where between two points the step is) and 2, `linear` 0 and 3, `monotone` 1 and 3.
@frozen public struct InterpolationMethod: Sendable {                                 // LAYOUT: read
  @usableFromInline @frozen enum Storage { case cardinal(CGFloat), catmullRom(CGFloat), step(CGFloat), linear, monotone }
  @usableFromInline var storage: Storage
  enum Kind { case linear, monotone, cardinal, catmullRom, stepStart, stepCenter, stepEnd }
  init(_ s: Storage) { storage = s }
  var kind: Kind {
    switch storage {
    case .linear: return .linear
    case .monotone: return .monotone
    case .cardinal: return .cardinal
    case .catmullRom: return .catmullRom
    case .step(let at): return at <= 0 ? .stepStart : at >= 1 ? .stepEnd : .stepCenter
    }
  }
  var value: CGFloat { switch storage { case .cardinal(let v), .catmullRom(let v), .step(let v): return v; default: return 0 } }
  public static var linear: InterpolationMethod { .init(.linear) }
  public static var monotone: InterpolationMethod { .init(.monotone) }
  // The tension without a value is 0, the alpha 0.5 (centripetal).
  public static var cardinal: InterpolationMethod { .init(.cardinal(0)) }
  public static func cardinal(tension: CGFloat) -> InterpolationMethod { .init(.cardinal(tension)) }
  public static var catmullRom: InterpolationMethod { .init(.catmullRom(0.5)) }
  public static func catmullRom(alpha: CGFloat) -> InterpolationMethod { .init(.catmullRom(alpha)) }
  public static var stepStart: InterpolationMethod { .init(.step(0)) }
  public static var stepCenter: InterpolationMethod { .init(.step(0.5)) }
  public static var stepEnd: InterpolationMethod { .init(.step(1)) }
}

/// One piece of a line: from `a` to `b`, bent towards the two others.
struct Piece { var a: CGPoint, c1: CGPoint, c2: CGPoint, b: CGPoint, isStraight = true
  var back: Piece { Piece(a: b, c1: c2, c2: c1, b: a, isStraight: isStraight) }
}
/// `turned`: the points are values of y, as in an area between two x.
func pieces(_ p: [CGPoint], _ m: InterpolationMethod, turned: Bool = false) -> [Piece] {
  guard p.count > 1 else { return [] }
  func straight(_ a: CGPoint, _ b: CGPoint) -> Piece { Piece(a: a, c1: a, c2: b, b: b) }
  if turned && m.kind != .linear { return pieces(p.map { CGPoint(x: $0.y, y: $0.x) }, m).map { s in
    func f(_ q: CGPoint) -> CGPoint { CGPoint(x: q.y, y: q.x) }
    return Piece(a: f(s.a), c1: f(s.c1), c2: f(s.c2), b: f(s.b), isStraight: s.isStraight) } }
  let n = p.count
  switch m.kind {
  case .linear: return (1 ..< n).map { straight(p[$0 - 1], p[$0]) }
  case .stepStart, .stepCenter, .stepEnd:
    return (1 ..< n).flatMap { i -> [Piece] in
      let a = p[i - 1], b = p[i], x = m.kind == .stepStart ? a.x : m.kind == .stepEnd ? b.x : (a.x + b.x) / 2
      let q = [a, CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y), b]
      return (1 ..< 4).compactMap { q[$0] == q[$0 - 1] ? nil : straight(q[$0 - 1], q[$0]) }
    }
  case .monotone:
    // Fritsch and Carlson, SIAM J. Numer. Anal. 17 (1980), with Steffen's choice of the slopes: no bump between two points.
    let h = (1 ..< n).map { p[$0].x - p[$0 - 1].x }, s = (1 ..< n).map { h[$0 - 1] == 0 ? 0 : (p[$0].y - p[$0 - 1].y) / h[$0 - 1] }
    var t = [CGFloat](repeating: 0, count: n)
    if n == 2 { return [straight(p[0], p[1])] }
    for i in 1 ..< n - 1 where s[i - 1] * s[i] > 0 {
      let q = (s[i - 1] * h[i] + s[i] * h[i - 1]) / (h[i - 1] + h[i])
      t[i] = (s[i] < 0 ? -1 : 1) * min(2 * abs(s[i - 1]), 2 * abs(s[i]), abs(q))
    }
    t[0] = (3 * s[0] - t[1]) / 2; t[n - 1] = (3 * s[n - 2] - t[n - 2]) / 2
    if t[0] * s[0] < 0 { t[0] = 0 }; if t[n - 1] * s[n - 2] < 0 { t[n - 1] = 0 }
    return (1 ..< n).map { i in let d = h[i - 1] / 3
      return Piece(a: p[i - 1], c1: CGPoint(x: p[i - 1].x + d, y: p[i - 1].y + d * t[i - 1]), c2: CGPoint(x: p[i].x - d, y: p[i].y - d * t[i]), b: p[i], isStraight: false) }
  case .cardinal:
    let k = (1 - m.value) / 6
    return (1 ..< n).map { i in
      let a = p[i - 1], b = p[i], o = i > 1 ? p[i - 2] : a, e = i + 1 < n ? p[i + 1] : b
      return Piece(a: a, c1: CGPoint(x: a.x + (b.x - o.x) * k, y: a.y + (b.y - o.y) * k), c2: CGPoint(x: b.x - (e.x - a.x) * k, y: b.y - (e.y - a.y) * k), b: b, isStraight: false)
    }
  case .catmullRom:
    // Barry and Goldman's curve as a Bezier curve: the distances to the power of alpha say how far apart the knots are.
    func far(_ a: CGPoint, _ b: CGPoint) -> CGFloat { pow(hypot(a.x - b.x, a.y - b.y), m.value) }
    return (1 ..< n).map { i in
      let a = p[i - 1], b = p[i], o = i > 1 ? p[i - 2] : a, e = i + 1 < n ? p[i + 1] : b
      let d1 = i > 1 ? far(o, a) : 0, d2 = far(a, b), d3 = i + 1 < n ? far(b, e) : 0
      func control(_ at: CGPoint, _ to: CGPoint, _ side: CGPoint, _ d: CGFloat) -> CGPoint {
        if d < 1e-9 || d2 < 1e-9 { return at == b ? CGPoint(x: b.x - (b.x - a.x) / 3, y: b.y - (b.y - a.y) / 3) : CGPoint(x: a.x + (b.x - a.x) / 3, y: a.y + (b.y - a.y) / 3) }
        let k = 2 * d * d + 3 * d * d2 + d2 * d2, w = 3 * d * (d + d2)
        func one(_ q: CGFloat, _ t: CGFloat, _ s: CGFloat) -> CGFloat { (d * d * t - d2 * d2 * s + k * q) / w }
        return CGPoint(x: one(at.x, to.x, side.x), y: one(at.y, to.y, side.y))
      }
      return Piece(a: a, c1: control(a, b, o, d1), c2: control(b, a, e, d3), b: b, isStraight: false)
    }
  }
}
extension Path {
  mutating func follow(_ s: [Piece]) { for p in s { if p.isStraight { addLine(to: p.b) } else { addCurve(to: p.b, control1: p.c1, control2: p.c2) } } }
}

// MARK: Symbols

public protocol ChartSymbolShape: Shape, Sendable {
  /// Where the symbol is when it has the size of a circle in the square from 0 to 1.
  var perceptualUnitRect: CGRect { get }
}
extension Circle: ChartSymbolShape { public var perceptualUnitRect: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) } }
public struct BasicChartSymbolShape: ChartSymbolShape {
  enum Kind: CaseIterable { case circle, square, triangle, diamond, pentagon, plus, cross, asterisk }
  let kind: Kind
  /// UNDOCUMENTED: as large as gives them the area of the circle, or for those of strokes a little larger than it.
  public var perceptualUnitRect: CGRect {
    let w: CGFloat
    switch kind { case .circle: w = 1; case .square: w = 0.886; case .triangle: w = 1.347; case .diamond: w = 1.253; case .pentagon: w = 1.149; case .plus, .cross, .asterisk: w = 1.15 }
    return CGRect(x: 0.5 - w / 2, y: 0.5 - w / 2, width: w, height: w)
  }
  public func path(in rect: CGRect) -> Path {
    let c = CGPoint(x: rect.midX, y: rect.midY), rx = rect.width / 2, ry = rect.height / 2
    func around(_ n: Int, _ up: CGFloat = 0) -> Path {
      Path { p in
        p.addLines((0 ..< n).map { i in let a = 2 * CGFloat.pi * CGFloat(i) / CGFloat(n); return CGPoint(x: c.x + sin(a) * rx, y: c.y + up * ry - cos(a) * ry) }); p.closeSubpath()
      }
    }
    func arms(_ angles: [CGFloat]) -> Path {
      Path { p in for a in angles { let r = min(rx, ry), d = CGPoint(x: sin(a) * r, y: cos(a) * r); p.move(to: CGPoint(x: c.x - d.x, y: c.y - d.y)); p.addLine(to: CGPoint(x: c.x + d.x, y: c.y + d.y)) } }
        .strokedPath(StrokeStyle(lineWidth: min(rx, ry) * 0.5))
    }
    switch kind {
    case .circle: return Path(ellipseIn: rect)
    case .square: return Path(rect)
    case .diamond: return around(4)
    case .pentagon: return around(5)
    case .triangle: return Path { p in p.addLines([CGPoint(x: rect.midX, y: rect.midY - ry * 0.933), CGPoint(x: rect.maxX, y: rect.midY + ry * 0.8), CGPoint(x: rect.minX, y: rect.midY + ry * 0.8)]); p.closeSubpath() }
    case .plus: return arms([0, .pi / 2])
    case .cross: return arms([.pi / 4, 3 * .pi / 4])
    case .asterisk: return arms([0, .pi / 3, 2 * .pi / 3])
    }
  }
  public func strokeBorder(lineWidth: CGFloat = 1) -> some ChartSymbolShape { StrokedSymbol(shape: self, style: StrokeStyle(lineWidth: lineWidth)) }
}
struct StrokedSymbol<S: ChartSymbolShape>: ChartSymbolShape {
  let shape: S, style: StrokeStyle
  var perceptualUnitRect: CGRect { shape.perceptualUnitRect }
  func path(in rect: CGRect) -> Path { shape.path(in: rect.insetBy(dx: style.lineWidth / 2, dy: style.lineWidth / 2)).strokedPath(style) }
}
extension ChartSymbolShape where Self: InsettableShape { public func strokeBorder(style: StrokeStyle) -> some ChartSymbolShape { StrokedSymbol(shape: self, style: style) } }
extension ChartSymbolShape where Self: InsettableShape { @_disfavoredOverload public func strokeBorder(lineWidth: CGFloat = 1) -> some ChartSymbolShape { StrokedSymbol(shape: self, style: StrokeStyle(lineWidth: lineWidth)) } }
extension ChartSymbolShape where Self == BasicChartSymbolShape {
  public static var circle: BasicChartSymbolShape { .init(kind: .circle) }
  public static var square: BasicChartSymbolShape { .init(kind: .square) }
  public static var triangle: BasicChartSymbolShape { .init(kind: .triangle) }
  public static var diamond: BasicChartSymbolShape { .init(kind: .diamond) }
  public static var pentagon: BasicChartSymbolShape { .init(kind: .pentagon) }
  public static var plus: BasicChartSymbolShape { .init(kind: .plus) }
  public static var cross: BasicChartSymbolShape { .init(kind: .cross) }
  public static var asterisk: BasicChartSymbolShape { .init(kind: .asterisk) }
}
@frozen public struct AnyChartSymbolShape: ChartSymbolShape {
  @usableFromInline let shape: any ChartSymbolShape
  public init(_ content: any ChartSymbolShape) { shape = content }
  public var perceptualUnitRect: CGRect { shape.perceptualUnitRect }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect) }
  /// Around `at`, as large as a circle of the area.
  func path(at p: CGPoint, area: CGFloat) -> Path {
    let s = 2 * (area / .pi).squareRoot(), u = perceptualUnitRect
    return path(in: CGRect(x: p.x + (u.minX - 0.5) * s, y: p.y + (u.minY - 0.5) * s, width: u.width * s, height: u.height * s))
  }
}

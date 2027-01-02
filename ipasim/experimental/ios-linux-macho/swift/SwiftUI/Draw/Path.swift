// Path: a CGPath in a Swift value.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

@frozen public struct Path: Equatable, LosslessStringConvertible, @unchecked Sendable {
  /// 33 bytes, of which the last says which case it is. LayoutProbe, whose copies of a Path come from Xcode's compiler, was given each tag with an
  /// object of ours in the first word: it keeps that object with the tags 2 to 5, not with 0, 1 and 6. A path here is always the last of those.
  @usableFromInline @frozen enum Storage { case rect(CGRect), ellipse(CGRect), second(_ApxPath), third(_ApxPath), fourth(_ApxPath), path(_ApxPath), empty }  // LAYOUT: probed
  @usableFromInline var _storage: Storage
  init(_apx p: CGMutablePath) { _storage = .path(_ApxPath(p)) }
  var _apx: _ApxPath { if case .path(let p) = _storage { return p }; fatalError("a Path that was not made here") }
  public init() { self.init(_apx: CGMutablePath()) }
  public init(_ path: CGPath) { self.init(_apx: path.mutableCopy()!) }
  public init(_ path: CGMutablePath) { self.init(_apx: path.mutableCopy()!) }
  public init(_ rect: CGRect) { self.init(CGPath(rect: rect, transform: nil)) }
  public init(ellipseIn rect: CGRect) { self.init(CGPath(ellipseIn: rect, transform: nil)) }
  /// UNDOCUMENTED: both styles of corner are arcs here.
  public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) { self.init(); addRoundedRect(in: rect, cornerSize: cornerSize, style: style) }
  public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
    let r = min(cornerRadius, min(abs(rect.width), abs(rect.height)) / 2)
    self.init(roundedRect: rect, cornerSize: CGSize(width: r, height: r), style: style)
  }
  public init(roundedRect rect: CGRect, cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) { self.init(); addRoundedRect(in: rect, cornerRadii: cornerRadii, style: style) }
  public init(_ callback: (inout Path) -> Void) { self.init(); callback(&self) }

  @frozen public enum Element: Equatable, Sendable { case move(to: CGPoint), line(to: CGPoint), quadCurve(to: CGPoint, control: CGPoint), curve(to: CGPoint, control1: CGPoint, control2: CGPoint), closeSubpath }

  /// Not the app's to change: the object that this value draws with.
  var cg: CGPath { _apx.path }
  public var cgPath: CGPath { cg.copy()! }
  public var isEmpty: Bool { cg.isEmpty }
  public var boundingRect: CGRect { isEmpty ? .null : cg.boundingBoxOfPath }
  public var currentPoint: CGPoint? { isEmpty ? nil : cg.currentPoint }
  public func contains(_ p: CGPoint, eoFill: Bool = false) -> Bool { cg.contains(p, using: eoFill ? .evenOdd : .winding) }
  public static func == (a: Path, b: Path) -> Bool { a._apx === b._apx || a._apx.path == b._apx.path }

  /// Before a change: a path that another value has too is copied.
  mutating func _apxOwn() -> CGMutablePath {
    var p = _apx
    _storage = .empty  // so that `p` is the only one when no other Path has it
    if !isKnownUniquelyReferenced(&p) { p = _ApxPath(p.path.mutableCopy()!) }
    _storage = .path(p)
    return p.path
  }
}
@usableFromInline final class _ApxPath { let path: CGMutablePath; init(_ p: CGMutablePath) { path = p } }

// MARK: Building

extension Path {
  public mutating func move(to end: CGPoint) { _apxOwn().move(to: end) }
  public mutating func addLine(to end: CGPoint) { _apxOwn().addLine(to: end) }
  public mutating func addQuadCurve(to p: CGPoint, control cp: CGPoint) { _apxOwn().addQuadCurve(to: p, control: cp) }
  public mutating func addCurve(to p: CGPoint, control1 cp1: CGPoint, control2 cp2: CGPoint) { _apxOwn().addCurve(to: p, control1: cp1, control2: cp2) }
  public mutating func closeSubpath() { let p = _apxOwn(); if !p.isEmpty { p.closeSubpath() } }
  public mutating func addRect(_ rect: CGRect, transform: CGAffineTransform = .identity) { _apxOwn().addRect(rect, transform: transform) }
  public mutating func addRects(_ rects: [CGRect], transform: CGAffineTransform = .identity) { _apxOwn().addRects(rects, transform: transform) }
  public mutating func addLines(_ lines: [CGPoint]) { if !lines.isEmpty { _apxOwn().addLines(between: lines) } }
  public mutating func addEllipse(in rect: CGRect, transform: CGAffineTransform = .identity) { _apxOwn().addEllipse(in: rect, transform: transform) }
  public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous, transform: CGAffineTransform = .identity) {
    let r = rect.standardized
    _apxOwn().addRoundedRect(in: r, cornerWidth: max(0, min(cornerSize.width, r.width / 2)), cornerHeight: max(0, min(cornerSize.height, r.height / 2)), transform: transform)
  }
  /// Leading is left here: a shape is mirrored as a whole.
  public mutating func addRoundedRect(in rect: CGRect, cornerRadii c: RectangleCornerRadii, style: RoundedCornerStyle = .continuous, transform: CGAffineTransform = .identity) {
    let r = rect.standardized
    // Where two corners need more than there is, all become smaller by the same factor.
    let sides: [(CGFloat, CGFloat)] = [(c.topLeading + c.topTrailing, r.width), (c.bottomLeading + c.bottomTrailing, r.width), (c.topLeading + c.bottomLeading, r.height), (c.topTrailing + c.bottomTrailing, r.height)]
    let k = sides.reduce(CGFloat(1)) { $1.0 > $1.1 && $1.0 > 0 ? min($0, $1.1 / $1.0) : $0 }
    let a = max(0, c.topLeading) * k, b = max(0, c.topTrailing) * k, d = max(0, c.bottomTrailing) * k, e = max(0, c.bottomLeading) * k, p = _apxOwn()
    let right = CGFloat(0), quarter = CGFloat.pi / 2
    func corner(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ from: CGFloat) {
      if radius > 0 { p.addArc(center: CGPoint(x: x, y: y), radius: radius, startAngle: from, endAngle: from + quarter, clockwise: false, transform: transform) }
    }
    p.move(to: CGPoint(x: r.minX + a, y: r.minY), transform: transform)
    p.addLine(to: CGPoint(x: r.maxX - b, y: r.minY), transform: transform); corner(r.maxX - b, r.minY + b, b, right - quarter)
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - d), transform: transform); corner(r.maxX - d, r.maxY - d, d, right)
    p.addLine(to: CGPoint(x: r.minX + e, y: r.maxY), transform: transform); corner(r.minX + e, r.maxY - e, e, quarter)
    p.addLine(to: CGPoint(x: r.minX, y: r.minY + a), transform: transform); corner(r.minX + a, r.minY + a, a, 2 * quarter)
    p.closeSubpath()
  }
  /// Clockwise as on a screen whose y goes up, which is how the documentation of UIKit and that of this one differ.
  public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle, clockwise: Bool, transform: CGAffineTransform = .identity) {
    _apxOwn().addArc(center: center, radius: radius, startAngle: CGFloat(startAngle.radians), endAngle: CGFloat(endAngle.radians), clockwise: clockwise, transform: transform)
  }
  public mutating func addRelativeArc(center: CGPoint, radius: CGFloat, startAngle: Angle, delta: Angle, transform: CGAffineTransform = .identity) {
    _apxOwn().addRelativeArc(center: center, radius: radius, startAngle: CGFloat(startAngle.radians), delta: CGFloat(delta.radians), transform: transform)
  }
  public mutating func addArc(tangent1End p1: CGPoint, tangent2End p2: CGPoint, radius: CGFloat, transform: CGAffineTransform = .identity) {
    _apxOwn().addArc(tangent1End: p1, tangent2End: p2, radius: radius, transform: transform)
  }
  public mutating func addPath(_ path: Path, transform: CGAffineTransform = .identity) { let other = path.cgPath; _apxOwn().addPath(other, transform: transform) }
}

// MARK: Made from another

extension Path {
  public func applying(_ transform: CGAffineTransform) -> Path { let p = CGMutablePath(); p.addPath(cg, transform: transform); return Path(_apx: p) }
  public func offsetBy(dx: CGFloat, dy: CGFloat) -> Path { applying(CGAffineTransform(translationX: dx, y: dy)) }
  public func strokedPath(_ style: StrokeStyle) -> Path {
    let line = style.dash.isEmpty ? cg : cg.copy(dashingWithPhase: style.dashPhase, lengths: style.dash)
    return Path(line.copy(strokingWithWidth: style.lineWidth, lineCap: style.lineCap, lineJoin: style.lineJoin, miterLimit: style.miterLimit))
  }
  public func forEach(_ body: (Element) -> Void) {
    withoutActuallyEscaping(body) { body in
      cg.applyWithBlock { e in
        let p = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: body(.move(to: p[0]))
        case .addLineToPoint: body(.line(to: p[0]))
        case .addQuadCurveToPoint: body(.quadCurve(to: p[1], control: p[0]))
        case .addCurveToPoint: body(.curve(to: p[2], control1: p[0], control2: p[1]))
        case .closeSubpath: body(.closeSubpath)
        @unknown default: break
        }
      }
    }
  }

  /// The part between two fractions of the length of the whole.
  public func trimmedPath(from start: CGFloat, to end: CGFloat) -> Path {
    let start = max(0, min(1, start)), end = max(0, min(1, end))
    if start <= 0 && end >= 1 { return self }
    if end <= start { return Path() }
    var pieces: [_ApxPiece] = [], at = CGPoint.zero, first = CGPoint.zero
    forEach { e in
      switch e {
      case .move(let p): at = p; first = p
      case .line(let p): pieces.append(_ApxPiece(at, nil, nil, p)); at = p
      case .quadCurve(let p, let c):
        pieces.append(_ApxPiece(at, CGPoint(x: at.x + (c.x - at.x) * 2 / 3, y: at.y + (c.y - at.y) * 2 / 3), CGPoint(x: p.x + (c.x - p.x) * 2 / 3, y: p.y + (c.y - p.y) * 2 / 3), p)); at = p
      case .curve(let p, let a, let b): pieces.append(_ApxPiece(at, a, b, p)); at = p
      case .closeSubpath: if at != first { pieces.append(_ApxPiece(at, nil, nil, first)) }; at = first
      }
    }
    let all = pieces.reduce(0) { $0 + $1.length }, from = all * start, to = all * end, out = CGMutablePath()
    var done: CGFloat = 0, last: CGPoint?
    for p in pieces {
      defer { done += p.length }
      if done + p.length <= from || done >= to || p.length <= 0 { continue }
      let cut = p.part(p.time(at: max(0, from - done)), p.time(at: min(p.length, to - done)))
      if last != cut.a { out.move(to: cut.a) }
      if let c = cut.c, let d = cut.d { out.addCurve(to: cut.b, control1: c, control2: d) } else { out.addLine(to: cut.b) }
      last = cut.b
    }
    return Path(_apx: out)
  }
}
/// A line or a cubic curve, with how far along it each of 32 steps is.
private struct _ApxPiece {
  let a: CGPoint, c: CGPoint?, d: CGPoint?, b: CGPoint, steps: [CGFloat]
  var length: CGFloat { steps.last ?? 0 }
  init(_ a: CGPoint, _ c: CGPoint?, _ d: CGPoint?, _ b: CGPoint) {
    self.a = a; self.c = c; self.d = d; self.b = b
    guard let c, let d else { steps = [0, hypot(b.x - a.x, b.y - a.y)]; return }
    var out: [CGFloat] = [0], from = a
    for i in 1 ... 32 {
      let t = CGFloat(i) / 32, u = 1 - t
      let k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
      let p = CGPoint(x: k0 * a.x + k1 * c.x + k2 * d.x + k3 * b.x, y: k0 * a.y + k1 * c.y + k2 * d.y + k3 * b.y)
      out.append(out[i - 1] + hypot(p.x - from.x, p.y - from.y)); from = p
    }
    steps = out
  }
  func time(at s: CGFloat) -> CGFloat {
    let n = steps.count - 1
    guard let i = steps.indices.dropFirst().first(where: { steps[$0] >= s }) else { return 1 }
    let part = steps[i] - steps[i - 1]
    return (CGFloat(i - 1) + (part > 0 ? (s - steps[i - 1]) / part : 0)) / CGFloat(n)
  }
  func part(_ t0: CGFloat, _ t1: CGFloat) -> (a: CGPoint, c: CGPoint?, d: CGPoint?, b: CGPoint) {
    func mix(_ p: CGPoint, _ q: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t) }
    guard let c, let d else { return (mix(a, b, t0), nil, nil, mix(a, b, t1)) }
    /// The point of the curve for a time of its own in each of the three steps of de Casteljau's: with two times these are the four points of a part.
    func at(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint { mix(mix(mix(a, c, x), mix(c, d, x), y), mix(mix(c, d, x), mix(d, b, x), y), z) }
    return (at(t0, t0, t0), at(t0, t0, t1), at(t0, t1, t1), at(t1, t1, t1))
  }
}

// MARK: As text

extension Path {
  /// UNDOCUMENTED: what the string is like, only that it can be read again. Here: numbers, then m, l, q, c or h.
  public var description: String {
    var out: [String] = []
    func s(_ p: CGPoint) -> String { "\(n(p.x)) \(n(p.y))" }
    func n(_ v: CGFloat) -> String { let d = Double(v); return d == d.rounded() && abs(d) < 1e15 ? "\(Int(d))" : "\(d)" }
    forEach { e in
      switch e {
      case .move(let p): out.append(s(p) + " m")
      case .line(let p): out.append(s(p) + " l")
      case .quadCurve(let p, let c): out.append("\(s(c)) \(s(p)) q")
      case .curve(let p, let a, let b): out.append("\(s(a)) \(s(b)) \(s(p)) c")
      case .closeSubpath: out.append("h")
      }
    }
    return out.joined(separator: " ")
  }
  public init?(_ string: String) {
    let p = CGMutablePath()
    var n: [CGFloat] = []
    for w in string.split(whereSeparator: \.isWhitespace) {
      if let v = Double(w) { n.append(CGFloat(v)); continue }
      func at(_ i: Int) -> CGPoint { CGPoint(x: n[i], y: n[i + 1]) }
      switch (w, n.count) {
      case ("m", 2): p.move(to: at(0))
      case ("l", 2) where !p.isEmpty: p.addLine(to: at(0))
      case ("q", 4) where !p.isEmpty: p.addQuadCurve(to: at(2), control: at(0))
      case ("c", 6) where !p.isEmpty: p.addCurve(to: at(4), control1: at(0), control2: at(2))
      case ("h", 0) where !p.isEmpty: p.closeSubpath()
      default: return nil
      }
      n = []
    }
    if !n.isEmpty { return nil }
    self.init(_apx: p)
  }
}
#endif

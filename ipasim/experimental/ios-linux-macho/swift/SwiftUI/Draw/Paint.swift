// What a style is at a place, and how it is painted: in a layer where that has one color, else into a context.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

/// A look, without UIKit's types, so that styles are tested natively. What follows dark mode does so until it is drawn.
public indirect enum _ApxFill {
  case color(red: Double, green: Double, blue: Double, alpha: Double)
  case native(AnyObject)                             // a UIColor
  case gradient(_ApxGradient)
  case material(Double)                              // how much of what is behind it is covered
  case image(_ApxTile)
  case opacity(Double, _ApxFill)
  case blended(Int32, _ApxFill)                      // a CGBlendMode
  case shadowed(_ApxShadow, _ApxFill)
  case anchored(CGRect, _ApxFill)                    // spread over this, whatever the place is
  case other(_ApxPainter)
}
/// Something that paints a place in its own way.
open class _ApxPainter {}
public struct _ApxGradient {
  public enum Kind: Equatable {
    case linear(from: UnitPoint, to: UnitPoint), radial(center: UnitPoint, from: CGFloat, to: CGFloat)
    /// In radians.
    case angular(center: UnitPoint, from: Double, to: Double)
    /// In parts of the size of the place.
    case elliptical(center: UnitPoint, from: CGFloat, to: CGFloat)
  }
  public var stops: [(at: CGFloat, fill: _ApxFill)], kind: Kind
}
public struct _ApxTile { public var image: AnyObject, part: CGRect, scale: CGFloat, origin = CGPoint.zero }
public struct _ApxShadow { public var color: _ApxFill, radius: CGFloat, x: CGFloat, y: CGFloat, isInner: Bool }

#if canImport(UIKit)
extension _ApxFill {
  /// The one color of a style that has one.
  var solid: UIColor? {
    switch self {
    case .color(let r, let g, let b, let a): return UIColor(red: r, green: g, blue: b, alpha: a)
    case .native(let c): return (c as! UIColor)
    case .opacity(let o, let f):
      if case .color(let r, let g, let b, let a) = f { return UIColor(red: r, green: g, blue: b, alpha: a * o) }
      guard let c = f.solid else { return nil }
      // Of a colour that follows dark mode: worked out when it is shown.
      return UIColor { t in let r = c.resolvedColor(with: t); return r.withAlphaComponent(r.cgColor.alpha * o) }
    case .material(let o): return _apxMaterial(o)
    case .anchored(_, let f): return f.solid
    case .gradient, .image, .blended, .shadowed, .other: return nil
    }
  }
  /// One colour for what can only have one: a control's tint. A gradient gives its first.
  var uiColor: UIColor {
    if let solid { return solid }
    switch self {
    case .gradient(let g): _apxGap("a gradient where one color is shown"); return g.stops.first?.fill.uiColor ?? .clear
    case .opacity(let o, let f): let c = f.uiColor; return UIColor { t in let r = c.resolvedColor(with: t); return r.withAlphaComponent(r.cgColor.alpha * o) }
    case .blended(_, let f), .shadowed(_, let f): _apxGap("a style with a blend mode or shadow where one color is shown"); return f.uiColor
    case .anchored(_, let f): return f.uiColor
    default: _apxGap("an image where one color is shown"); return .clear
    }
  }

  /// Whether it is drawn as `o` is, each with the traits of its view. A painter of its own way may always draw something else.
  func looks(like o: _ApxFill, _ t: UITraitCollection, _ u: UITraitCollection) -> Bool {
    switch (self, o) {
    case (.color(let a, let b, let c, let d), .color(let e, let f, let g, let h)): return a == e && b == f && c == g && d == h
    case (.native(let a), .native(let b)): return (a as! UIColor).resolvedColor(with: t).isEqual((b as! UIColor).resolvedColor(with: u))
    case (.material(let a), .material(let b)): return a == b && t.userInterfaceStyle == u.userInterfaceStyle
    case (.gradient(let a), .gradient(let b)): return a.kind == b.kind && a.stops.count == b.stops.count && zip(a.stops, b.stops).allSatisfy { $0.at == $1.at && $0.fill.looks(like: $1.fill, t, u) }
    case (.image(let a), .image(let b)): return a.image === b.image && a.part == b.part && a.scale == b.scale && a.origin == b.origin
    case (.opacity(let a, let f), .opacity(let b, let g)): return a == b && f.looks(like: g, t, u)
    case (.blended(let a, let f), .blended(let b, let g)): return a == b && f.looks(like: g, t, u)
    case (.anchored(let a, let f), .anchored(let b, let g)): return a == b && f.looks(like: g, t, u)
    case (.shadowed(let a, let f), .shadowed(let b, let g)):
      return a.radius == b.radius && a.x == b.x && a.y == b.y && a.isInner == b.isInner && a.color.looks(like: b.color, t, u) && f.looks(like: g, t, u)
    default: return false
    }
  }

  /// Paints what is inside of `path`, or along it, as a part of `box`.
  func paint(_ path: CGPath, _ line: StrokeStyle?, _ how: FillStyle, in c: CGContext, box: CGRect, _ t: UITraitCollection, alpha: CGFloat = 1) {
    if let color = solid {
      c.setShouldAntialias(how.isAntialiased)
      c.addPath(path)
      let k = color.resolvedColor(with: t).cgColor
      let shown = alpha < 1 ? k.copy(alpha: k.alpha * alpha)! : k
      if let line { c.setStrokeColor(shown); line.set(in: c); c.strokePath() } else { c.setFillColor(shown); c.fillPath(using: how.isEOFilled ? .evenOdd : .winding) }
      return
    }
    switch self {
    case .anchored(let r, let f): f.paint(path, line, how, in: c, box: r, t, alpha: alpha)
    case .opacity(let o, let f): f.paint(path, line, how, in: c, box: box, t, alpha: alpha * o)
    case .blended(let m, let f): c.saveGState(); c.setBlendMode(CGBlendMode(rawValue: m)!); f.paint(path, line, how, in: c, box: box, t, alpha: alpha); c.restoreGState()
    case .shadowed(let s, let f):
      c.saveGState()
      let color = s.color.uiColor.resolvedColor(with: t).cgColor
      if s.isInner {
        f.paint(path, line, how, in: c, box: box, t, alpha: alpha)
        // The shadow of all around the shape, which falls into it.
        c.addPath(line.map { Path(path).strokedPath($0).cg } ?? path); c.clip(using: how.isEOFilled ? .evenOdd : .winding)
        c.setShadow(offset: CGSize(width: s.x, height: s.y), blur: s.radius * 2, color: color)
        c.setFillColor(color)
        c.addRect(path.boundingBox.insetBy(dx: -100, dy: -100)); c.addPath(path); c.fillPath(using: .evenOdd)
      } else {
        c.setShadow(offset: CGSize(width: s.x, height: s.y), blur: s.radius * 2, color: color)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        f.paint(path, line, how, in: c, box: box, t, alpha: alpha)
        c.endTransparencyLayer()
      }
      c.restoreGState()
    case .gradient(let g):
      c.saveGState(); c.setShouldAntialias(how.isAntialiased)
      c.addPath(line.map { Path(path).strokedPath($0).cg } ?? path)
      c.clip(using: line == nil && how.isEOFilled ? .evenOdd : .winding)
      c.setAlpha(alpha)
      g.draw(in: c, box, t)
      c.restoreGState()
    case .image(let i):
      c.saveGState()
      c.addPath(line.map { Path(path).strokedPath($0).cg } ?? path)
      c.clip(using: line == nil && how.isEOFilled ? .evenOdd : .winding)
      c.setAlpha(alpha)
      i.draw(in: c, box, path.boundingBox)
      c.restoreGState()
    case .other(let p):
      c.saveGState()
      c.addPath(line.map { Path(path).strokedPath($0).cg } ?? path)
      c.clip(using: line == nil && how.isEOFilled ? .evenOdd : .winding)
      c.setAlpha(alpha); c.beginTransparencyLayer(auxiliaryInfo: nil)
      (p as! _ApxDrawingPainter).draw(c, box, t)
      c.endTransparencyLayer(); c.restoreGState()
    default: break
    }
  }
}
class _ApxDrawingPainter: _ApxPainter { func draw(_ c: CGContext, _ box: CGRect, _ t: UITraitCollection) {} }
extension StrokeStyle {
  func set(in c: CGContext) {
    c.setLineWidth(lineWidth); c.setLineCap(lineCap); c.setLineJoin(lineJoin); c.setMiterLimit(miterLimit)
    if dash.contains(where: { $0 > 0 }) { c.setLineDash(phase: dashPhase, lengths: dash) } else { c.setLineDash(phase: 0, lengths: []) }
  }
  /// How far from the path the line can reach.
  var reach: CGFloat { lineWidth / 2 * (lineJoin == .miter ? max(1, miterLimit) : lineCap == .square ? 1.5 : 1) }
}
/// Over what is behind, which a shape on the screen shows blurred (`behind`). In a Canvas and in text it shines through as it is.
private func _apxMaterial(_ cover: Double) -> UIColor { UIColor { t in t.userInterfaceStyle == .dark ? UIColor(white: 0.12, alpha: cover) : UIColor(white: 0.97, alpha: cover) } }
extension _ApxFill {
  /// What a layer does with what is behind it.
  var behind: [Any]? { switch self { case .material: [[1, 20]]; case .opacity(_, let f), .anchored(_, let f): f.behind; default: nil } }
}

extension _ApxGradient {
  func draw(in c: CGContext, _ box: CGRect, _ t: UITraitCollection) {
    guard !stops.isEmpty else { return }
    func at(_ p: UnitPoint) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: box.minY + p.y * box.height) }
    let colors = stops.map { $0.fill.uiColor.resolvedColor(with: t).cgColor }, places = stops.map { max(0, min(1, $0.at)) }
    func gradient(_ colors: [CGColor], _ places: [CGFloat]) -> CGGradient? { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: places) }
    let both: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    switch kind {
    case .linear(let from, let to):
      if let g = gradient(colors, places) { c.drawLinearGradient(g, start: at(from), end: at(to), options: both) }
    case .radial(let center, let from, let to):
      if let g = gradient(colors, places) { c.drawRadialGradient(g, startCenter: at(center), startRadius: from, endCenter: at(center), endRadius: to, options: both) }
    case .elliptical(let center, let from, let to):
      guard box.width > 0, box.height > 0, let g = gradient(colors, places) else { return }
      c.translateBy(x: at(center).x, y: at(center).y); c.scaleBy(x: box.width, y: box.height)
      c.drawRadialGradient(g, startCenter: .zero, startRadius: from, endCenter: .zero, endRadius: to, options: both)
    case .angular(let center, let from, let to):
      // Less than a full turn: what is missing has the first and the last color, half of it each. More than one: the last turn is seen.
      let turn = 2 * Double.pi, all = abs(to - from)
      var k = colors, l = places, start = from
      if to < from { k.reverse(); l = l.reversed().map { 1 - $0 }; start = to }
      if all < turn - 1e-9 {
        let part = CGFloat(all / turn), half = (1 + part) / 2
        l = l.map { $0 * part }
        l += [part, half, half, 1]; k += [k[k.count - 1], k[k.count - 1], k[0], k[0]]
      } else if all > turn + 1e-9 {
        let part = CGFloat(turn / all)                         // of the gradient that the last turn has
        l = l.map { ($0 - (1 - part)) / part }; start += all - turn
        if let i = l.lastIndex(where: { $0 < 0 }), i + 1 < l.count {
          let f = -l[i] / (l[i + 1] - l[i])
          k[i] = UIColor(cgColor: k[i]).mixed(with: UIColor(cgColor: k[i + 1]), by: Double(f)).cgColor; l[i] = 0
          k.removeFirst(i); l.removeFirst(i)
        }
      }
      if let g = gradient(k, l) { c.drawConicGradient(g, center: at(center), angle: CGFloat(start)) }
    }
  }
}
extension UIColor {
  /// The same on a light screen and on a dark one. Two that are worked out when they are shown are not equal, though they are made alike.
  func isAlike(_ o: UIColor) -> Bool {
    isEqual(o) || [UIUserInterfaceStyle.light, .dark].allSatisfy { s in let t = UITraitCollection(userInterfaceStyle: s); return resolvedColor(with: t).isEqual(o.resolvedColor(with: t)) }
  }
  func mixed(with o: UIColor, by f: Double) -> UIColor {
    let a = rgba, b = o.rgba
    return UIColor(red: a[0] + (b[0] - a[0]) * f, green: a[1] + (b[1] - a[1]) * f, blue: a[2] + (b[2] - a[2]) * f, alpha: a[3] + (b[3] - a[3]) * f)
  }
  var rgba: [Double] {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: &a); return [Double(r), Double(g), Double(b), Double(a)]
  }
}
extension _ApxTile {
  /// The part of the image, again and again from the corner of the place.
  func draw(in c: CGContext, _ place: CGRect, _ reach: CGRect) {
    let box = place.offsetBy(dx: origin.x, dy: origin.y)
    let image = self.image as! UIImage, all = image.size
    let one = CGSize(width: all.width * part.width * scale, height: all.height * part.height * scale)
    guard one.width >= 1, one.height >= 1 else { return }
    UIGraphicsPushContext(c)
    var y = box.minY + ((reach.minY - box.minY) / one.height).rounded(.down) * one.height
    while y < reach.maxY {
      var x = box.minX + ((reach.minX - box.minX) / one.width).rounded(.down) * one.width
      while x < reach.maxX {
        c.saveGState(); c.clip(to: CGRect(origin: CGPoint(x: x, y: y), size: one))
        image.draw(in: CGRect(x: x - all.width * part.minX * scale, y: y - all.height * part.minY * scale, width: all.width * scale, height: all.height * scale))
        c.restoreGState()
        x += one.width
      }
      y += one.height
    }
    UIGraphicsPopContext()
  }
}

/// Draws what it is told, over a place that can be larger than the view that it stands in.
final class _ApxPaintView: UIView {
  /// Who sets it says whether that is to be drawn.
  var paint: ((CGContext, UITraitCollection) -> Void)?
  init() { super.init(frame: .zero); isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false; contentMode = .redraw }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  override func draw(_ r: CGRect) {
    guard let c = UIGraphicsGetCurrentContext() else { return }
    c.saveGState(); c.translateBy(x: -frame.minX, y: -frame.minY)
    paint?(c, traitCollection)
    c.restoreGState()
  }
  override func traitCollectionDidChange(_ p: UITraitCollection?) { super.traitCollectionDidChange(p); if p?.userInterfaceStyle != traitCollection.userInterfaceStyle { setNeedsDisplay() } }
}
#endif

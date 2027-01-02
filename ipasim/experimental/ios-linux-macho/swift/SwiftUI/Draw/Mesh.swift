// MeshGradient: colors at the points of a bent grid.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct MeshGradient: ShapeStyle, View, Equatable, Sendable {
  public typealias Body = _ShapeView<Rectangle, MeshGradient>
  @frozen public struct BezierPoint: Equatable, Sendable {
    public var position: SIMD2<Float>, leadingControlPoint: SIMD2<Float>, topControlPoint: SIMD2<Float>, trailingControlPoint: SIMD2<Float>, bottomControlPoint: SIMD2<Float>
    public init(position: SIMD2<Float>, leadingControlPoint: SIMD2<Float>, topControlPoint: SIMD2<Float>, trailingControlPoint: SIMD2<Float>, bottomControlPoint: SIMD2<Float>) {
      self.position = position; self.leadingControlPoint = leadingControlPoint; self.topControlPoint = topControlPoint; self.trailingControlPoint = trailingControlPoint; self.bottomControlPoint = bottomControlPoint
    }
  }
  public enum Locations: Equatable, Sendable { case points([SIMD2<Float>]), bezierPoints([BezierPoint]) }
  public enum Colors: Equatable, Sendable { case colors([Color]), resolvedColors([Color.Resolved]) }
  public var width: Int, height: Int, locations: Locations, colors: Colors, background: Color, smoothsColors: Bool, colorSpace: Gradient.ColorSpace
  nonisolated public init(width: Int, height: Int, locations: Locations, colors: Colors, background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
    self.width = width; self.height = height; self.locations = locations; self.colors = colors; self.background = background; self.smoothsColors = smoothsColors; self.colorSpace = colorSpace
  }
  nonisolated public init(width: Int, height: Int, points: [SIMD2<Float>], colors: [Color], background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
    self.init(width: width, height: height, locations: .points(points), colors: .colors(colors), background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
  }
  nonisolated public init(width: Int, height: Int, points: [SIMD2<Float>], resolvedColors: [Color.Resolved], background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
    self.init(width: width, height: height, locations: .points(points), colors: .resolvedColors(resolvedColors), background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
  }
  nonisolated public init(width: Int, height: Int, bezierPoints: [BezierPoint], colors: [Color], background: Color = .clear, smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
    self.init(width: width, height: height, locations: .bezierPoints(bezierPoints), colors: .colors(colors), background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
  }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.other(_ApxMesh(s, e)).at(level: level) }
}
/// UNDOCUMENTED: the curves between the points. Here they are lines, or the Bézier curves that were given, and the colors go evenly or slow down at the points.
private final class _ApxMesh: _ApxDrawingPainter {
  let mesh: MeshGradient, colors: [UIColor], background: UIColor
  init(_ m: MeshGradient, _ e: EnvironmentValues) {
    mesh = m; background = m.background.box.kind.fill(e).uiColor
    switch m.colors {
    case .colors(let c): colors = c.map { $0.box.kind.fill(e).uiColor }
    case .resolvedColors(let c): colors = c.map { UIColor(cgColor: $0.cgColor) }
    }
  }
  override func draw(_ c: CGContext, _ box: CGRect, _ t: UITraitCollection) {
    c.setFillColor(background.resolvedColor(with: t).cgColor); c.fill(box)
    let w = mesh.width, h = mesh.height, k = colors.map { $0.resolvedColor(with: t).rgba.map(Float.init) }.map { SIMD4($0[0], $0[1], $0[2], $0[3]) }
    guard w > 1, h > 1, k.count == w * h else { _apxGap("a MeshGradient whose colors are not width x height"); return }
    var at: [SIMD2<Float>], curves: [MeshGradient.BezierPoint]?
    switch mesh.locations {
    case .points(let p): at = p
    case .bezierPoints(let p): at = p.map(\.position); curves = p
    }
    guard at.count == w * h else { _apxGap("a MeshGradient whose points are not width x height"); return }
    func bent(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>, _ f: Float) -> SIMD2<Float> { let g = 1 - f; return a * (g * g * g) + b * (3 * g * g * f) + c * (3 * g * f * f) + d * (f * f * f) }
    let n = max(4, min(24, Int(max(box.width, box.height)) / max(w, h) / 3))
    func smooth(_ f: Float) -> Float { mesh.smoothsColors ? f * f * (3 - 2 * f) : f }
    c.setShouldAntialias(false)
    for y in 0 ..< h - 1 { for x in 0 ..< w - 1 {
      let i = y * w + x, a = at[i], b = at[i + 1], d = at[i + w], e = at[i + w + 1]
      // A place in the patch: between its four sides (a Coons patch).
      func place(_ u: Float, _ v: Float) -> CGPoint {
        let flat = (a * (1 - u) + b * u) * (1 - v) + (d * (1 - u) + e * u) * v
        var p = flat
        if let q = curves {
          let top = bent(a, q[i].trailingControlPoint, q[i + 1].leadingControlPoint, b, u), bottom = bent(d, q[i + w].trailingControlPoint, q[i + w + 1].leadingControlPoint, e, u)
          let left = bent(a, q[i].bottomControlPoint, q[i + w].topControlPoint, d, v), right = bent(b, q[i + 1].bottomControlPoint, q[i + w + 1].topControlPoint, e, v)
          p = top * (1 - v) + bottom * v + left * (1 - u) + right * u - flat
        }
        return CGPoint(x: box.minX + CGFloat(p.x) * box.width, y: box.minY + CGFloat(p.y) * box.height)
      }
      for j in 0 ..< n { for l in 0 ..< n {
        let u = Float(l) / Float(n), v = Float(j) / Float(n), s = 1 / Float(n), fu = smooth(u + s / 2), fv = smooth(v + s / 2)
        let q = (k[i] * (1 - fu) + k[i + 1] * fu) * (1 - fv) + (k[i + w] * (1 - fu) + k[i + w + 1] * fu) * fv
        c.setFillColor(red: CGFloat(q.x), green: CGFloat(q.y), blue: CGFloat(q.z), alpha: CGFloat(q.w))
        c.move(to: place(u, v)); c.addLine(to: place(u + s, v)); c.addLine(to: place(u + s, v + s)); c.addLine(to: place(u, v + s)); c.closePath(); c.fillPath()
      } }
    } }
  }
}
#endif

// Effects as values: what `visualEffect` and `scrollTransition` give for a place. `_ApxEffect.show` puts one on a view.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

public protocol VisualEffect: Sendable, Animatable {
#if !APX_CLIENT
  /// Ours: what is to be done, the innermost first.
  static func _apxPart(_ e: Self) -> [_ApxVisualStep]
#endif
}
public enum _ApxVisualStep: Sendable {
  case opacity(Double), offset(CGSize), scale(CGSize, UnitPoint), rotation(Double, UnitPoint), turn(Double, SIMD3<Double>, UnitPoint, CGFloat, CGFloat), blur(CGFloat, Bool), matrix([Double])
  case shader(Shader, Shader.UsageType, CGSize, Bool)
}
extension VisualEffect { public static func _apxPart(_ e: Self) -> [_ApxVisualStep] { _apxGap("the visual effect \(Self.self)"); return [] } }
public struct EmptyVisualEffect: VisualEffect {
  public init() {}
  public static func _apxPart(_ e: Self) -> [_ApxVisualStep] { [] }
}
struct _ApxVisual<Base: VisualEffect>: VisualEffect {
  var base: Base, step: _ApxVisualStep
  static func _apxPart(_ e: Self) -> [_ApxVisualStep] { Base._apxPart(e.base) + [e.step] }
}
extension VisualEffect {
  public func opacity(_ opacity: Double) -> some VisualEffect { _ApxVisual(base: self, step: .opacity(opacity)) }
  public func offset(_ offset: CGSize) -> some VisualEffect { _ApxVisual(base: self, step: .offset(offset)) }
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some VisualEffect { offset(CGSize(width: x, height: y)) }
  public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some VisualEffect { _ApxVisual(base: self, step: .scale(scale, anchor)) }
  public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some VisualEffect { scaleEffect(CGSize(width: s, height: s), anchor: anchor) }
  public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some VisualEffect { scaleEffect(CGSize(width: x, height: y), anchor: anchor) }
  public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some VisualEffect { _ApxVisual(base: self, step: .rotation(angle.radians, anchor)) }
  public func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) -> some VisualEffect {
    _ApxVisual(base: self, step: .turn(angle.radians, SIMD3(Double(axis.x), Double(axis.y), Double(axis.z)), anchor, anchorZ, perspective))
  }
  public func blur(radius: CGFloat, opaque: Bool = false) -> some VisualEffect { _ApxVisual(base: self, step: .blur(radius, opaque)) }
  public func brightness(_ amount: Double) -> some VisualEffect { _ApxVisual(base: self, step: .matrix(_ApxColorMatrix.brightness(amount).m)) }
  public func contrast(_ amount: Double) -> some VisualEffect { _ApxVisual(base: self, step: .matrix(_ApxColorMatrix.contrast(amount).m)) }
  public func grayscale(_ amount: Double) -> some VisualEffect { _ApxVisual(base: self, step: .matrix(_ApxColorMatrix.saturation(1 - amount).m)) }
  public func saturation(_ amount: Double) -> some VisualEffect { _ApxVisual(base: self, step: .matrix(_ApxColorMatrix.saturation(amount).m)) }
  public func hueRotation(_ angle: Angle) -> some VisualEffect { _ApxVisual(base: self, step: .matrix(_ApxColorMatrix.hue(angle.radians).m)) }
}
extension _ApxEffect {
  /// All steps in this one view, whose size is `size`.
  func show<E: VisualEffect>(_ e: E, _ size: CGSize) { show(steps: E._apxPart(e), size) }
  func show(steps: [_ApxVisualStep], _ size: CGSize) {
    var t = CATransform3DIdentity, alpha = 1.0, filters: [Any] = []
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    let e = context.environment
    func around(_ a: UnitPoint, _ m: CATransform3D) -> CATransform3D {
      let a = e.seen(a)
      let x = a.x * size.width - center.x, y = a.y * size.height - center.y
      return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), m), CATransform3DMakeTranslation(x, y, 0))
    }
    for s in steps {
      switch s {
      case .opacity(let o): alpha *= max(0, min(1, o))
      // UNDOCUMENTED: to the right from right to left too, as `offset` of a view, and as the frames of the proxy that it is reckoned from.
      case .offset(let o): t = CATransform3DConcat(t, CATransform3DMakeTranslation(o.width, o.height, 0))
      case .scale(let z, let a): t = CATransform3DConcat(t, around(a, CATransform3DMakeScale(z.width, z.height, 1)))
      case .rotation(let r, let a): t = CATransform3DConcat(t, around(a, CATransform3DMakeRotation(CGFloat(r), 0, 0, 1)))
      case .turn(let r, let x, let a, let z, let p):
        var eye = CATransform3DIdentity
        eye.m34 = -p / max(1, max(size.width, size.height))
        let m = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(0, 0, -z), CATransform3DMakeRotation(CGFloat(r), CGFloat(x.x), CGFloat(x.y), CGFloat(x.z))), CATransform3DMakeTranslation(0, 0, z))
        t = CATransform3DConcat(t, around(a, CATransform3DConcat(m, eye)))
      case .blur(let r, let isOpaque): if r > 0 { filters.append(_apxBlur(Double(r), isOpaque)) }
      case .matrix(let m): filters.append(_ApxColorMatrix(m: m).filter)
      case .shader(let s, let use, let reach, let isEnabled): if isEnabled, let f = s.effect(e, use, reach: reach) { filters.append(f) }
      }
    }
    ui.alpha = CGFloat(alpha); ui.layer.transform = t; ui.layer.filters = filters.isEmpty ? nil : filters
  }
}
#endif

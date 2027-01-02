// Effects on what a view draws, which the layout does not see: each is a view around the content's.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// Lets touches through to what lies behind, but where its content is, which can stand outside of it.
class _ApxEffectView: UIView {
  /// Set by a clip: only what is in it is touched.
  var limit: ((CGPoint) -> Bool)?
  /// Set by `contentShape`: all of it is touched, though nothing be drawn there.
  var isTouched = false
  init() { super.init(frame: .zero) }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  /// The place that the layout gave, whatever the transform makes of it.
  override var frame: CGRect {
    get { CATransform3DIsIdentity(layer.transform) ? super.frame : CGRect(x: center.x - layer.anchorPoint.x * bounds.width, y: center.y - layer.anchorPoint.y * bounds.height, width: bounds.width, height: bounds.height) }
    set {
      if CATransform3DIsIdentity(layer.transform) && layer.anchorPoint == CGPoint(x: 0.5, y: 0.5) { super.frame = newValue; return }
      bounds = CGRect(origin: bounds.origin, size: newValue.size)
      center = CGPoint(x: newValue.minX + layer.anchorPoint.x * newValue.width, y: newValue.minY + layer.anchorPoint.y * newValue.height)
    }
  }
  func turn(around a: UnitPoint) {
    if layer.anchorPoint == CGPoint(x: a.x, y: a.y) { return }
    let f = frame; layer.anchorPoint = CGPoint(x: a.x, y: a.y); frame = f
  }
  override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { hitTest(p, with: e) != nil }
  override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? {
    if isHidden || alpha < 0.01 || !isUserInteractionEnabled { return nil }
    if let limit, !limit(p) { return nil }
    for v in subviews.reversed() { if let hit = v.hitTest(v.convert(p, from: self), with: e) { return hit } }
    return isTouched ? self : nil
  }
}
class _ApxEffect: _ApxWrapper {
  let ui = _ApxEffectView()
  override var view: _ApxView? { ui }
  /// Runs with each new size.
  var sized: ((CGRect) -> Void)?
  override func arrange(_ r: CGRect) { super.arrange(r); sized?(CGRect(origin: .zero, size: r.size)) }
  /// What `sized` read has changed.
  override func update() { if let f = frame { sized?(CGRect(origin: .zero, size: f.size)) } }
  static func make<M, C: View>(_ m: M, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ tune: @escaping (_ApxEffect, M) -> Void) -> _ApxNode {
    _ApxEachNode<M, _ApxEffect>.make(m, c, old, cx, new: { _ApxEffect($0, $1) }, tune: tune)
  }
}

/// An app's own effect: what a view draws goes through a transform that depends on its size.
public protocol GeometryEffect: Animatable, ViewModifier where Body == Never {
  func effectValue(size: CGSize) -> ProjectionTransform
}
extension GeometryEffect {
  /// UNDOCUMENTED here: GeometryProxy says where the layout has a view, so what `ignoredByLayout` keeps from it is not seen anyway.
  public func ignoredByLayout() -> _IgnoredByLayoutEffect<Self> { _IgnoredByLayoutEffect(self) }
}
@frozen public struct _IgnoredByLayoutEffect<Base: GeometryEffect>: GeometryEffect {   // LAYOUT: guess
  public var base: Base
  @inlinable public init(_ base: Base) { self.base = base }
  public func effectValue(size: CGSize) -> ProjectionTransform { base.effectValue(size: size) }
  public var animatableData: Base.AnimatableData { get { base.animatableData } set { base.animatableData = newValue } }
}
extension _IgnoredByLayoutEffect: Equatable where Base: Equatable {}
extension ProjectionTransform {
  var layerTransform: CATransform3D { CATransform3D(m11: m11, m12: m12, m13: 0, m14: m13, m21: m21, m22: m22, m23: 0, m24: m23, m31: 0, m32: 0, m33: 1, m34: 0, m41: m31, m42: m32, m43: 0, m44: m33) }
}
extension _ApxEffect {
  /// An app's effect has no other way in than the default of `ViewModifier._apxNode`: it knows no requirement of ours.
  static func node<E: GeometryEffect, C: View>(of m: E, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    make(m, c, old, cx) { w, m in
      w.ui.turn(around: .topLeading)
      w.sized = { [unowned w] r in w.ui.layer.transform = _apxTracking(w) { m.effectValue(size: r.size) }.layerTransform }
      if let f = w.frame { w.sized!(CGRect(origin: .zero, size: f.size)) }
    }
  }
}

@frozen public struct _OpacityEffect: ViewModifier {                             // LAYOUT: probed
  public typealias Body = Never
  public var opacity: Double
  @inlinable public init(opacity: Double) { self.opacity = opacity }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in w.fade(0, to: [m.opacity]) { w.ui.alpha = CGFloat(max(0, min(1, $0[0]))) } }
  }
}
@frozen public struct _HiddenModifier: ViewModifier {
  public typealias Body = Never
  @inlinable public init() {}
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEffect.make(m, c, old, cx) { w, _ in w.ui.isHidden = true } }
}
@frozen public struct _ScaleEffect: ViewModifier {                               // LAYOUT: probed
  public typealias Body = Never
  public var scale: CGSize
  public var anchor: UnitPoint
  @inlinable public init(scale: CGSize, anchor: UnitPoint = .center) { self.scale = scale; self.anchor = anchor }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.ui.turn(around: w.context.environment.seen(m.anchor))
      w.fade(0, to: [Double(m.scale.width), Double(m.scale.height)]) { w.ui.transform = CGAffineTransform(scaleX: CGFloat($0[0]), y: CGFloat($0[1])) }
    }
  }
}
@frozen public struct _RotationEffect: ViewModifier {                            // LAYOUT: probed
  public typealias Body = Never
  public var angle: Angle
  public var anchor: UnitPoint
  @inlinable public init(angle: Angle, anchor: UnitPoint = .center) { self.angle = angle; self.anchor = anchor }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.ui.turn(around: w.context.environment.seen(m.anchor))
      w.fade(0, to: [m.angle.radians]) { w.ui.transform = CGAffineTransform(rotationAngle: CGFloat($0[0])) }
    }
  }
}
/// UNDOCUMENTED: how near the eye is: with a perspective of 1 as far as the longer side.
@frozen public struct _Rotation3DEffect: ViewModifier {                          // LAYOUT: probed
  public typealias Body = Never
  public var angle: Angle
  public var axis: (x: CGFloat, y: CGFloat, z: CGFloat)
  public var anchor: UnitPoint
  public var anchorZ: CGFloat
  public var perspective: CGFloat
  @inlinable public init(angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) {
    self.angle = angle; self.axis = axis; self.anchor = anchor; self.anchorZ = anchorZ; self.perspective = perspective
  }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.ui.turn(around: w.context.environment.seen(m.anchor))
      var n = [m.angle.radians, Double(m.axis.x), Double(m.axis.y), Double(m.axis.z), Double(m.anchorZ), Double(m.perspective)], size = w.frame?.size ?? .zero
      func apply() {
        var eye = CATransform3DIdentity
        let side = max(size.width, size.height)
        if side > 0 { eye.m34 = -CGFloat(n[5]) / side }
        let z = CGFloat(n[4])
        var t = CATransform3DMakeTranslation(0, 0, -z)
        t = CATransform3DConcat(t, CATransform3DMakeRotation(CGFloat(n[0]), CGFloat(n[1]), CGFloat(n[2]), CGFloat(n[3])))
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, 0, z))
        w.ui.layer.transform = CATransform3DConcat(t, eye)
      }
      w.sized = { size = $0.size; apply() }
      w.fade(0, to: n) { n = $0; apply() }
    }
  }
}
@frozen public struct _ProjectionEffect: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  public var transform: ProjectionTransform
  @inlinable public init(transform: ProjectionTransform) { self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxTransformEffect._apxNode(_ApxTransformEffect(t: m.transform), c, old, cx) }
}
@frozen public struct _TransformEffect: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  public var transform: CGAffineTransform
  @inlinable public init(transform: CGAffineTransform) { self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxTransformEffect._apxNode(_ApxTransformEffect(t: ProjectionTransform(m.transform)), c, old, cx) }
}
struct _ApxTransformEffect: ViewModifier {
  typealias Body = Never
  var t: ProjectionTransform
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.ui.turn(around: .topLeading)
      let t = m.t
      w.fade(0, to: [t.m11, t.m12, t.m13, t.m21, t.m22, t.m23, t.m31, t.m32, t.m33].map(Double.init)) { v in
        let n = v.map { CGFloat($0) }
        w.ui.layer.transform = CATransform3D(m11: n[0], m12: n[1], m13: 0, m14: n[2], m21: n[3], m22: n[4], m23: 0, m24: n[5], m31: 0, m32: 0, m33: 1, m34: 0, m41: n[6], m42: n[7], m43: 0, m44: n[8])
      }
    }
  }
}
@frozen public struct _ShadowEffect: ViewModifier {                              // LAYOUT: probed
  public typealias Body = Never
  public var color: Color
  public var radius: CGFloat
  public var offset: CGSize
  @inlinable public init(color: Color, radius: CGFloat, offset: CGSize) { self.color = color; self.radius = radius; self.offset = offset }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      let l = w.ui.layer
      w.fade(1, to: m.color.box.kind.fill(w.context.environment), traits: w.context.environment.traits) {
        let k = $0.resolvedColor(with: w.context.environment.traits).cgColor
        l.shadowColor = k.copy(alpha: 1); l.shadowOpacity = Float(k.alpha)
      }
      w.fade(0, to: [Double(m.radius), Double(m.offset.width), Double(m.offset.height)]) { l.shadowRadius = CGFloat($0[0]); l.shadowOffset = CGSize(width: $0[1], height: $0[2]) }
    }
  }
}

// MARK: What the renderer does with the picture of a layer (its `filters`, frameworks/QuartzCore/CARenderer.m)

@frozen public struct _BlurEffect: ViewModifier {                                // LAYOUT: probed
  public typealias Body = Never
  public var radius: CGFloat
  public var isOpaque: Bool
  @inlinable public init(radius: CGFloat, isOpaque: Bool) { self.radius = radius; self.isOpaque = isOpaque }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.fade(0, to: [Double(m.radius)]) { w.ui.layer.filters = $0[0] > 0 ? [_apxBlur($0[0], m.isOpaque)] : nil }
    }
  }
}
/// UNDOCUMENTED: an opaque one has no transparent pixel within the view: what it has there of a color is seen in full.
func _apxBlur(_ radius: Double, _ isOpaque: Bool) -> [NSNumber] { isOpaque ? [1, NSNumber(value: radius), 1] : [1, NSNumber(value: radius)] }
/// Rows of red, green, blue and alpha: what of each of them, and what is added, makes the new one.
struct _ApxColorMatrix {
  var m: [Double]
  static let identity = _ApxColorMatrix(m: [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0])
  private static let r = 0.2126, g = 0.7152, b = 0.0722
  static func saturation(_ s: Double) -> Self {
    let t = 1 - s
    return Self(m: [r * t + s, g * t, b * t, 0, 0, r * t, g * t + s, b * t, 0, 0, r * t, g * t, b * t + s, 0, 0, 0, 0, 0, 1, 0])
  }
  static func brightness(_ a: Double) -> Self { Self(m: [1, 0, 0, 0, a, 0, 1, 0, 0, a, 0, 0, 1, 0, a, 0, 0, 0, 1, 0]) }
  static func contrast(_ c: Double) -> Self { let o = 0.5 * (1 - c); return Self(m: [c, 0, 0, 0, o, 0, c, 0, 0, o, 0, 0, c, 0, o, 0, 0, 0, 1, 0]) }
  /// As the specification of filter effects of the web has it.
  static func hue(_ a: Double) -> Self {
    let c = cos(a), s = sin(a)
    return Self(m: [0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0,
                    0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
                    0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0, 0, 0, 0, 1, 0])
  }
  static let inversion = Self(m: [-1, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0, 0, -1, 0, 1, 0, 0, 0, 1, 0])
  static func multiply(_ c: [Double]) -> Self { Self(m: [c[0], 0, 0, 0, 0, 0, c[1], 0, 0, 0, 0, 0, c[2], 0, 0, 0, 0, 0, c[3], 0]) }
  static let luminance = Self(m: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, r, g, b, 0, 0])
  var filter: [NSNumber] { ([2] + m).map { NSNumber(value: $0) } }
}
/// UNDOCUMENTED: the numbers. The weights of the colors are those of sRGB's luminance.
struct _ApxColorEffect: ViewModifier {
  typealias Body = Never
  enum Kind: Equatable { case saturation(Double), brightness(Double), contrast(Double), hue(Double), inversion, multiply(Color), luminance }
  var kind: Kind
  func matrix(_ e: EnvironmentValues) -> _ApxColorMatrix {
    switch kind {
    case .saturation(let a): .saturation(a)
    case .brightness(let a): .brightness(a)
    case .contrast(let a): .contrast(a)
    case .hue(let a): .hue(a)
    case .inversion: .inversion
    case .multiply(let c): .multiply(c.box.kind.fill(e).uiColor.resolvedColor(with: e.traits).rgba)
    case .luminance: .luminance
    }
  }
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in
      w.fade(0, to: m.matrix(w.context.environment).m) { w.ui.layer.filters = $0 == _ApxColorMatrix.identity.m ? nil : [_ApxColorMatrix(m: $0).filter] }
    }
  }
}
@frozen public struct _SaturationEffect: ViewModifier {                          // LAYOUT: probed
  public typealias Body = Never
  public var amount: Double
  @inlinable public init(amount: Double) { self.amount = amount }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .saturation(m.amount)), c, old, cx) }
}
@frozen public struct _BrightnessEffect: ViewModifier {      // LAYOUT: probed
  public typealias Body = Never
  public var amount: Double
  @inlinable public init(amount: Double) { self.amount = amount }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .brightness(m.amount)), c, old, cx) }
}
@frozen public struct _ContrastEffect: ViewModifier {        // LAYOUT: probed
  public typealias Body = Never
  public var amount: Double
  @inlinable public init(amount: Double) { self.amount = amount }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .contrast(m.amount)), c, old, cx) }
}
@frozen public struct _GrayscaleEffect: ViewModifier {       // LAYOUT: probed
  public typealias Body = Never
  public var amount: Double
  @inlinable public init(amount: Double) { self.amount = amount }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .saturation(1 - m.amount)), c, old, cx) }
}
@frozen public struct _HueRotationEffect: ViewModifier {     // LAYOUT: probed
  public typealias Body = Never
  public var angle: Angle
  @inlinable public init(angle: Angle) { self.angle = angle }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .hue(m.angle.radians)), c, old, cx) }
}
@frozen public struct _ColorInvertEffect: ViewModifier {     // LAYOUT: probed
  public typealias Body = Never
  @inlinable public init() {}
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .inversion), c, old, cx) }
}
@frozen public struct _ColorMultiplyEffect: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  public var color: Color
  @inlinable public init(color: Color) { self.color = color }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .multiply(m.color)), c, old, cx) }
}
@frozen public struct _LuminanceToAlphaEffect: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  @inlinable public init() {}
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxColorEffect._apxNode(_ApxColorEffect(kind: .luminance), c, old, cx) }
}
@frozen public struct _BlendModeEffect: ViewModifier {                           // LAYOUT: probed
  public typealias Body = Never
  public var blendMode: BlendMode
  @inlinable public init(blendMode: BlendMode) { self.blendMode = blendMode }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in w.ui.layer.compositingFilter = m.blendMode.layerName.map { [3, $0] as [Any] } }
  }
}
extension BlendMode {
  /// What a layer calls it.
  var layerName: String? {
    switch self {
    case .normal: return nil
    case .sourceAtop: return "sourceAtop"
    case .destinationOver: return "destOver"
    case .destinationOut: return "destOut"
    case .plusLighter: return "plusL"
    case .plusDarker: return "plusD"
    default: return "\(self)BlendMode"
    }
  }
}
public struct _DrawingGroupEffect: ViewModifier {
  public typealias Body = Never
  public var options: Int
  init() { options = 0 }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _CompositingGroupEffect._apxNode(_CompositingGroupEffect(), c, old, cx) }
}
/// Its content is drawn by itself first: a blend mode inside does not reach what is behind.
@frozen public struct _CompositingGroupEffect: ViewModifier {
  public typealias Body = Never
  @inlinable public init() {}
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEffect.make(m, c, old, cx) { w, _ in w.ui.layer.filters = [[1, 0]] } }
}

// MARK: clip, mask, the shape of touches

@frozen public struct _ClipEffect<ClipShape: Shape>: ViewModifier {              // LAYOUT: probed
  public typealias Body = Never
  public var shape: ClipShape
  public var style: FillStyle
  @inlinable public init(shape: ClipShape, style: FillStyle = FillStyle()) { self.shape = shape; self.style = style }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxClip<ClipShape>>.make(m, c, old, cx, new: { _ApxClip($0, $1) }, tune: { w, m in w.take(m.shape, m.style) })
  }
}
final class _ApxClip<S: Shape>: _ApxEffect {
  private var shown: S?, target: S?, style = FillStyle(), path: CGPath?
  func take(_ s: S, _ f: FillStyle) {
    let was = shown
    style = f
    if let target, _apxSame(target, s) { redraw(); return }
    target = s
    if let was, S.AnimatableData.self != EmptyAnimatableData.self, was.animatableData != s.animatableData {
      animate(0, to: s, from: was) { [unowned self] in shown = $0; redraw() }
    } else { shown = s; redraw() }
    ui.limit = { [weak self] p in self.flatMap { n in n.path?.contains(p, using: n.style.isEOFilled ? .evenOdd : .winding) } ?? true }
  }
  override func arrange(_ r: CGRect) { super.arrange(r); redraw() }
  override func update() { redraw() }
  private func redraw() {
    guard let shown, let size = frame?.size else { return }
    let box = CGRect(origin: .zero, size: size), d = shown.watched(in: box, at: self), l = ui.layer
    let p = d.line.map { Path(d.path.cg).strokedPath($0).cg } ?? d.path.cg
    path = p
    // A corner radius costs less than a mask, and moves along with an animated frame.
    var radius: CGFloat?
    switch shown {
    case is Rectangle: radius = 0
    case let r as RoundedRectangle where r.cornerSize.width == r.cornerSize.height: radius = min(r.cornerSize.width, min(size.width, size.height) / 2)
    case is Capsule: radius = min(size.width, size.height) / 2
    case is Circle where abs(size.width - size.height) < 0.01: radius = size.width / 2
    default: break
    }
    if let radius { l.mask = nil; l.cornerRadius = radius; ui.clipsToBounds = true; return }
    ui.clipsToBounds = false; l.cornerRadius = 0
    let m = l.mask as? CAShapeLayer ?? CAShapeLayer()
    m.frame = box; m.path = p; m.fillRule = style.isEOFilled ? .evenOdd : .nonZero
    if l.mask !== m { l.mask = m }
  }
}

@frozen public struct _MaskEffect<Mask: View>: ViewModifier {                    // LAYOUT: probed
  public typealias Body = Never
  public var mask: Mask
  @inlinable public init(mask: Mask) { self.mask = mask }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxMasked>.make(m, c, old, cx, new: { _ApxMasked($0, $1) }, tune: { w, m in w.show(m.mask, .center) })
  }
}
@frozen public struct _MaskAlignmentEffect<Mask: View>: ViewModifier {           // LAYOUT: probed
  public typealias Body = Never
  public var alignment: Alignment
  public var mask: Mask
  @inlinable public init(alignment: Alignment, @ViewBuilder mask: () -> Mask) { self.alignment = alignment; self.mask = mask() }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxMasked>.make(m, c, old, cx, new: { _ApxMasked($0, $1) }, tune: { w, m in w.show(m.mask, m.alignment) })
  }
}
final class _ApxMasked: _ApxEffect {
  /// Holds the views of the mask, which are not among those of the screen.
  private final class Holder: _ApxNode {
    let ui = UIView()
    override var view: _ApxView? { ui }
    override var elements: [_ApxNode] { [self] }
  }
  private var alignment = Alignment.center
  override var drawn: [_ApxNode] { [inside] }
  func show<V: View>(_ v: V, _ a: Alignment) {
    if a != alignment { alignment = a; sizeChanged() }
    let h = children.first as? Holder ?? Holder(context)
    if children.isEmpty { children = [h]; context.host.viewsChanged(h) }
    h.context = context
    h.isNew = isNew  // made while a layout asks for its elements: nothing above has to hear of it now
    h.only(_ApxLayoutView(layout: ZStackLayout(alignment: a), content: v), context)
    h.isNew = false
    if ui.mask !== h.ui { ui.mask = h.ui }
  }
  override func arrange(_ r: CGRect) {
    super.arrange(r)
    guard let h = children.first as? Holder, let n = h.children.first else { return }
    let p = ProposedViewSize(r.size), z = n.size(p)
    var at = alignment.origin(of: ViewDimensions(node: n, size: z), in: r.size)
    if context.environment.layoutDirection == .rightToLeft { at.x = r.width - at.x - z.width }
    h.setFrame(h.ui, CGRect(origin: .zero, size: r.size))
    n.place(CGRect(origin: at, size: z), p)
  }
}

struct _ApxFlip: ViewModifier {
  let isOn: Bool
  @Environment(\.layoutDirection) private var direction
  func body(content: Content) -> some View { content.scaleEffect(x: isOn && direction == .rightToLeft ? -1 : 1, y: 1) }
}
extension View {
  @inlinable nonisolated public func opacity(_ opacity: Double) -> some View { modifier(_OpacityEffect(opacity: opacity)) }
  @inlinable nonisolated public func hidden() -> some View { modifier(_HiddenModifier()) }
  nonisolated public func flipsForRightToLeftLayoutDirection(_ enabled: Bool) -> some View { modifier(_ApxFlip(isOn: enabled)) }
  @inlinable nonisolated public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View { modifier(_ScaleEffect(scale: scale, anchor: anchor)) }
  @inlinable nonisolated public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View { scaleEffect(CGSize(width: s, height: s), anchor: anchor) }
  @inlinable nonisolated public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View { scaleEffect(CGSize(width: x, height: y), anchor: anchor) }
  @inlinable nonisolated public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View { modifier(_RotationEffect(angle: angle, anchor: anchor)) }
  @inlinable nonisolated public func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) -> some View {
    modifier(_Rotation3DEffect(angle: angle, axis: axis, anchor: anchor, anchorZ: anchorZ, perspective: perspective))
  }
  nonisolated public func projectionEffect(_ transform: ProjectionTransform) -> some View { modifier(_ProjectionEffect(transform: transform)) }
  nonisolated public func transformEffect(_ transform: CGAffineTransform) -> some View { modifier(_TransformEffect(transform: transform)) }
  @inlinable nonisolated public func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View {
    modifier(_ShadowEffect(color: color, radius: radius, offset: CGSize(width: x, height: y)))
  }
  @inlinable nonisolated public func blur(radius: CGFloat, opaque: Bool = false) -> some View { modifier(_BlurEffect(radius: radius, isOpaque: opaque)) }
  @inlinable nonisolated public func saturation(_ amount: Double) -> some View { modifier(_SaturationEffect(amount: amount)) }
  nonisolated public func brightness(_ amount: Double) -> some View { modifier(_BrightnessEffect(amount: amount)) }
  nonisolated public func contrast(_ amount: Double) -> some View { modifier(_ContrastEffect(amount: amount)) }
  nonisolated public func grayscale(_ amount: Double) -> some View { modifier(_GrayscaleEffect(amount: amount)) }
  nonisolated public func hueRotation(_ angle: Angle) -> some View { modifier(_HueRotationEffect(angle: angle)) }
  nonisolated public func colorInvert() -> some View { modifier(_ColorInvertEffect()) }
  nonisolated public func colorMultiply(_ color: Color) -> some View { modifier(_ColorMultiplyEffect(color: color)) }
  nonisolated public func luminanceToAlpha() -> some View { modifier(_LuminanceToAlphaEffect()) }
  @inlinable nonisolated public func blendMode(_ blendMode: BlendMode) -> some View { modifier(_BlendModeEffect(blendMode: blendMode)) }
  @inlinable nonisolated public func compositingGroup() -> some View { modifier(_CompositingGroupEffect()) }
  /// The picture is the same as without it; `opaque` and `colorMode` are about how it is made.
  nonisolated public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View { modifier(_CompositingGroupEffect()) }

  @inlinable nonisolated public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View { modifier(_ClipEffect(shape: shape, style: style)) }
  @inlinable nonisolated public func clipped(antialiased: Bool = false) -> some View { clipShape(Rectangle(), style: FillStyle(antialiased: antialiased)) }
  @inlinable nonisolated public func cornerRadius(_ radius: CGFloat, antialiased: Bool = true) -> some View { clipShape(RoundedRectangle(cornerRadius: radius), style: FillStyle(antialiased: antialiased)) }
  @inlinable nonisolated public func mask<Mask: View>(_ mask: Mask) -> some View { modifier(_MaskEffect(mask: mask)) }
  @inlinable nonisolated public func mask<Mask: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> Mask) -> some View { modifier(_MaskAlignmentEffect(alignment: alignment, mask: mask)) }
}
#endif

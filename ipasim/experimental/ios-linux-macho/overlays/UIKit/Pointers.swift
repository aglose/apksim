@_exported import UIKit

// The effects and shapes of pointers and of hovering, which are enumerations and structures in Swift and classes in Objective-C.

/// How a view answers to a hand or a pointer over it.
public protocol UIHoverEffect {
  var _apxObject: any __UIHoverEffect { get }
}
public struct UIHoverAutomaticEffect: UIHoverEffect {
  public init() {}
  public var _apxObject: any __UIHoverEffect { __UIHoverAutomaticEffect() }
}
public struct UIHoverHighlightEffect: UIHoverEffect {
  public init() {}
  public var _apxObject: any __UIHoverEffect { __UIHoverHighlightEffect() }
}
public struct UIHoverLiftEffect: UIHoverEffect {
  public init() {}
  public var _apxObject: any __UIHoverEffect { __UIHoverLiftEffect() }
}
extension UIHoverEffect where Self == UIHoverAutomaticEffect { public static var automatic: UIHoverAutomaticEffect { .init() } }
extension UIHoverEffect where Self == UIHoverHighlightEffect { public static var highlight: UIHoverHighlightEffect { .init() } }
extension UIHoverEffect where Self == UIHoverLiftEffect { public static var lift: UIHoverLiftEffect { .init() } }

extension UIHoverStyle {
  @MainActor @preconcurrency public convenience init(effect: some UIHoverEffect, shape: UIShape? = nil) {
    self.init(__effect: effect._apxObject, shape: shape?.object)
  }
  @MainActor @preconcurrency public convenience init(shape: UIShape? = nil) { self.init(__shape: shape?.object) }
  @MainActor @preconcurrency public var shape: UIShape? {
    get { __shape.map(UIShape.init(object:)) }
    set { __shape = newValue?.object }
  }
  @MainActor @preconcurrency public var effect: any UIHoverEffect {
    get {
      switch __effect {
      case let e as __UIPointerEffect: UIPointerEffect(e)
      case is __UIHoverHighlightEffect: UIHoverHighlightEffect()
      case is __UIHoverLiftEffect: UIHoverLiftEffect()
      default: UIHoverAutomaticEffect()
      }
    }
    set { __effect = newValue._apxObject }
  }
}

/// A shape that is known only when the place that it is for is.
public protocol UIShapeProvider: Equatable {
  typealias Context = UIShape.ResolutionContext
  typealias Resolved = UIShape.Resolved
  func resolve(in context: Context) -> Resolved
}

public struct UIShape: UIShapeProvider, CustomStringConvertible, CustomDebugStringConvertible {
  let object: __UIShape
  init(object: __UIShape) { self.object = object }
  public init(_ provider: some UIShapeProvider) { object = __UIShape(provider: Provider(provider)) }

  public static var rect: UIShape { UIShape(object: .rect) }
  public static var capsule: UIShape { UIShape(object: .capsule) }
  public static var circle: UIShape { UIShape(object: .circle) }
  public static func rect(cornerRadius: CGFloat, cornerCurve: UICornerCurve = .automatic, maskedCorners: UIRectCorner = .allCorners) -> UIShape {
    UIShape(object: __UIShape.make(cornerRadius: cornerRadius, cornerCurve: cornerCurve, maskedCorners: maskedCorners))
  }
  public static func fixedRect(_ rect: CGRect, cornerRadius: CGFloat = 0, cornerCurve: UICornerCurve = .automatic, maskedCorners: UIRectCorner = .allCorners) -> UIShape {
    UIShape(object: __UIShape.make(fixed: rect, cornerRadius: cornerRadius, cornerCurve: cornerCurve, maskedCorners: maskedCorners))
  }
  public static func path(_ path: UIBezierPath) -> UIShape { UIShape(object: __UIShape(bezierPath: path)) }
  public func inset(by insets: UIEdgeInsets) -> UIShape { UIShape(object: object.applying(insets)) }
  public func inset(by amount: CGFloat) -> UIShape { UIShape(object: object.applyingInset(amount)) }
  public func resolve(in context: ResolutionContext) -> Resolved { Resolved(object.resolvedShape(in: context.object)) }
  public var description: String { object.description }
  public var debugDescription: String { object.description }

  /// A shape at the place that it was asked for.
  public struct Resolved: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let object: __UIResolvedShape
    init(_ object: __UIResolvedShape) { (self.object, shape) = (object, UIShape(object: object.shape)) }
    public let shape: UIShape
    public var boundingRect: CGRect { object.boundingRect }
    public var path: UIBezierPath { object.path }
    public func inset(by insets: UIEdgeInsets) -> Resolved { Resolved(object.applying(insets)) }
    public func inset(by amount: CGFloat) -> Resolved { Resolved(object.applyingInset(amount)) }
    public var description: String { object.description }
    public var debugDescription: String { object.description }
  }
  public struct ResolutionContext {
    let object: __UIShapeResolutionContext
    public var contentShape: Resolved { Resolved(object.contentShape) }
  }
  private final class Provider: NSObject, __UIShapeProvider {
    let resolver: (ResolutionContext) -> Resolved
    let value: Any
    let equals: (Any) -> Bool
    init<P: UIShapeProvider>(_ p: P) { (resolver, value, equals) = (p.resolve(in:), p, { $0 as? P == p }) }
    func resolvedShape(in context: __UIShapeResolutionContext) -> __UIResolvedShape { resolver(ResolutionContext(object: context)).object }
    override func isEqual(_ other: Any?) -> Bool { (other as? Provider).map { equals($0.value) } ?? false }
    override var hash: Int { 0 }
  }
}

/// What happens to a view under the pointer.
public enum UIPointerEffect: UIHoverEffect, Equatable, @unchecked Sendable {
  case automatic(UITargetedPreview)
  case highlight(UITargetedPreview)
  case lift(UITargetedPreview)
  case hover(UITargetedPreview, preferredTintMode: TintMode = .overlay, prefersShadow: Bool = false, prefersScaledContent: Bool = true)

  public enum TintMode: Sendable { case none, overlay, underlay }

  public var preview: UITargetedPreview {
    switch self { case .automatic(let p), .highlight(let p), .lift(let p), .hover(let p, _, _, _): p }
  }
  init(_ object: __UIPointerEffect) {
    switch object {
    case let e as __UIPointerHoverEffect:
      let mode: TintMode = switch e.preferredTintMode { case .none: .none; case .underlay: .underlay; default: .overlay }
      self = .hover(e.preview, preferredTintMode: mode, prefersShadow: e.prefersShadow, prefersScaledContent: e.prefersScaledContent)
    case is __UIPointerHighlightEffect: self = .highlight(object.preview)
    case is __UIPointerLiftEffect: self = .lift(object.preview)
    default: self = .automatic(object.preview)
    }
  }
  var object: __UIPointerEffect {
    switch self {
    case .automatic(let p): return __UIPointerEffect(preview: p)
    case .highlight(let p): return __UIPointerHighlightEffect(preview: p)
    case .lift(let p): return __UIPointerLiftEffect(preview: p)
    case .hover(let p, let mode, let shadow, let scaled):
      let e = __UIPointerHoverEffect(preview: p)
      e.preferredTintMode = switch mode { case .none: .none; case .overlay: .overlay; case .underlay: .underlay }
      e.prefersShadow = shadow
      e.prefersScaledContent = scaled
      return e
    }
  }
  public var _apxObject: any __UIHoverEffect { object }
}

/// What the pointer itself looks like.
public enum UIPointerShape {
  case path(UIBezierPath)
  case roundedRect(CGRect, radius: CGFloat = UIPointerShape.defaultCornerRadius)
  case verticalBeam(length: CGFloat)
  case horizontalBeam(length: CGFloat)
  /// UNDOCUMENTED: the number is ours.
  public static let defaultCornerRadius: CGFloat = 8

  init(_ s: __UIPointerShape) {
    if let path = s._apxPath { self = .path(path) }
    else if s._apxAxis == .vertical { self = .verticalBeam(length: s._apxLength) }
    else if s._apxAxis == .horizontal { self = .horizontalBeam(length: s._apxLength) }
    else { self = .roundedRect(s._apxRect, radius: s._apxRadius < 0 ? Self.defaultCornerRadius : s._apxRadius) }
  }
  var object: __UIPointerShape {
    switch self {
    case .path(let path): __UIPointerShape(path: path)
    case .roundedRect(let rect, let radius): __UIPointerShape(roundedRect: rect, cornerRadius: radius)
    case .verticalBeam(let length): __UIPointerShape.beam(withPreferredLength: length, axis: .vertical)
    case .horizontalBeam(let length): __UIPointerShape.beam(withPreferredLength: length, axis: .horizontal)
    }
  }
}

extension UIPointerStyle {
  @MainActor @preconcurrency public convenience init(effect: UIPointerEffect, shape: UIPointerShape? = nil) {
    self.init(__effect: effect.object, shape: shape?.object)
  }
  @MainActor @preconcurrency public convenience init(shape: UIPointerShape, constrainedAxes: UIAxis = []) {
    self.init(__shape: shape.object, constrainedAxes: constrainedAxes)
  }
}

extension UIPointerRegion {
  @MainActor @preconcurrency public convenience init(rect: CGRect, identifier: AnyHashable? = nil) {
    self.init(__rect: rect, identifier: identifier.map { $0 as AnyObject as! NSObjectProtocol })
  }
  @MainActor @preconcurrency public var identifier: AnyHashable? { __identifier as? AnyHashable }
}

extension UIPointerAccessory {
  public struct Position: Sendable {
    /// UNDOCUMENTED: the number is ours, and that of the positions in UIPointerInteraction.m.
    public static let defaultOffset: CGFloat = 12
    public var offset, angle: CGFloat
    public init(offset: CGFloat = Position.defaultOffset, angle: CGFloat = 0) { (self.offset, self.angle) = (offset, angle) }
    public static var top: Position { Position() }
    public static var topRight: Position { Position(angle: .pi / 4) }
    public static var right: Position { Position(angle: .pi / 2) }
    public static var bottomRight: Position { Position(angle: .pi * 3 / 4) }
    public static var bottom: Position { Position(angle: .pi) }
    public static var bottomLeft: Position { Position(angle: .pi * 5 / 4) }
    public static var left: Position { Position(angle: .pi * 3 / 2) }
    public static var topLeft: Position { Position(angle: .pi * 7 / 4) }
    var object: __UIPointerAccessoryPosition { __UIPointerAccessoryPosition(offset: offset, angle: angle) }
  }
  @MainActor @preconcurrency public convenience init(_ shape: UIPointerShape, position: Position) { self.init(__shape: shape.object, position: position.object) }
  @MainActor @preconcurrency public class func arrow(_ position: Position) -> Self { __arrowAccessory(with: position.object) }
  @MainActor @preconcurrency public var shape: UIPointerShape { UIPointerShape(__shape) }
}

extension UIButton {
  public typealias PointerStyleProvider = (UIButton, UIPointerEffect, UIPointerShape) -> UIPointerStyle?
  @MainActor @preconcurrency public var pointerStyleProvider: PointerStyleProvider? {
    get { __pointerStyleProvider.map { ask in { ask($0, $1.object, $2.object) } } }
    set { __pointerStyleProvider = newValue.map { ask in { ask($0, UIPointerEffect($1), UIPointerShape($2)) } } }
  }
}

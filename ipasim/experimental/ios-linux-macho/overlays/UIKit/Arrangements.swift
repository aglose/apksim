// Two controllers over each other or side by side: the arrangements are values in Swift, and become objects when a controller takes them.
import Foundation
@_exported import UIKit

extension UIArrangementViewController {
  public struct ViewPlacement: Hashable, Sendable {
    let number: Int
    var object: __UIArrangementViewControllerViewPlacement { self == .primary ? .primary : .secondary }
    public static var primary: ViewPlacement { ViewPlacement(number: 1) }
    public static var secondary: ViewPlacement { ViewPlacement(number: 2) }
  }
  public struct ViewState {
    public let isHidden: Bool
    public let splitAxis: UIAxis
    public let zIndex: Int
  }
  public protocol Arrangement {
    associatedtype ViewProperties
    var defaultViewProperties: ViewProperties { get }
    mutating func setViewProperties(_ properties: ViewProperties, for placement: ViewPlacement)
  }
  @MainActor @preconcurrency public final func updateArrangement<A: Arrangement>(_ arrangement: A, animated: Bool = false) {
    // UNDOCUMENTED: what an arrangement of an app's own does. The documentation names no way to say how it lays out; nothing changes here.
    guard let known = arrangement as? any ArrangementObject else { return }
    __update(known.object, animated: animated)
  }
  @MainActor @preconcurrency public final func viewController(for placement: ViewPlacement) -> UIViewController? { __viewController(for: placement.object) }
  @MainActor @preconcurrency public final func setViewController(_ viewController: UIViewController?, for placement: ViewPlacement, animated: Bool = false) {
    __setViewController(viewController, for: placement.object, animated: animated)
  }
  @MainActor @preconcurrency public final func placement(for viewController: UIViewController) -> ViewPlacement? {
    switch __placement(for: viewController) {
    case .primary: return .primary
    case .secondary: return .secondary
    default: return nil
    }
  }
  @MainActor @preconcurrency public final func state(for placement: ViewPlacement) -> ViewState? {
    __state(for: placement.object).map { ViewState(isHidden: $0.isHidden, splitAxis: $0.splitAxis, zIndex: $0.zIndex) }
  }
}
extension UIArrangementViewController.Arrangement where Self == UIOverlayArrangement {
  public static var overlay: UIOverlayArrangement { UIOverlayArrangement() }
}
extension UIArrangementViewController.Arrangement where Self == UISplitArrangement {
  public static var split: UISplitArrangement { UISplitArrangement() }
}
protocol ArrangementObject {
  @MainActor var object: __UIArrangement { get }
}

/// The first view over the second one, or beside it on a folded device.
public struct UIOverlayArrangement: UIArrangementViewController.Arrangement, ArrangementObject {
  public struct ViewProperties: Hashable {
    public var edge: NSDirectionalRectEdge = []
    public static func == (a: ViewProperties, b: ViewProperties) -> Bool { a.edge == b.edge }
    public func hash(into hasher: inout Hasher) { hasher.combine(edge.rawValue) }
  }
  private var along = UIAxis.both
  private var properties: [UIArrangementViewController.ViewPlacement: ViewProperties] = [:]
  public init() {}
  public func axes(_ axes: UIAxis) -> UIOverlayArrangement {
    var a = self
    a.along = axes
    return a
  }
  public var defaultViewProperties: ViewProperties { ViewProperties() }
  public mutating func setViewProperties(_ properties: ViewProperties, for placement: UIArrangementViewController.ViewPlacement) { self.properties[placement] = properties }
  @MainActor var object: __UIArrangement {
    let a = __UIOverlayArrangement()
    a.axes = along
    for (placement, from) in properties {
      let p = __UIOverlayArrangementViewProperties()
      p.edge = from.edge
      a.setViewProperties(p, for: placement.object)
    }
    return a
  }
}

/// Both views beside each other.
public struct UISplitArrangement: UIArrangementViewController.Arrangement, ArrangementObject {
  public struct Dimension: Hashable, Sendable {
    enum Kind: Hashable { case automatic, intrinsic, absolute(CGFloat), fractional(CGFloat) }
    let kind: Kind
    public static var automatic: Dimension { Dimension(kind: .automatic) }
    public static var intrinsic: Dimension { Dimension(kind: .intrinsic) }
    public static func absolute(_ dimension: CGFloat) -> Dimension { Dimension(kind: .absolute(dimension)) }
    public static func fractional(_ dimension: CGFloat) -> Dimension { Dimension(kind: .fractional(dimension)) }
    @MainActor var object: __UISplitArrangementDimension {
      switch kind {
      case .automatic: return .automatic()
      case .intrinsic: return .intrinsic()
      case .absolute(let v): return .absoluteDimension(v)
      case .fractional(let v): return .fractionalDimension(v)
      }
    }
  }
  public struct DimensionRange: Hashable, Sendable {
    public var minimum = Dimension.automatic
    public var preferred = Dimension.automatic
    public var maximum = Dimension.automatic
    public init() {}
    @MainActor var object: __UISplitArrangementDimensionRange {
      let r = __UISplitArrangementDimensionRange()
      (r.minimum, r.preferred, r.maximum) = (minimum.object, preferred.object, maximum.object)
      return r
    }
  }
  public struct ViewProperties: Hashable {
    public var width = DimensionRange()
    public var height = DimensionRange()
    public var layoutPriority: CGFloat = 0
  }
  private var along = UIAxis.both
  private var properties: [UIArrangementViewController.ViewPlacement: ViewProperties] = [:]
  public init() {}
  public func axes(_ axes: UIAxis) -> UISplitArrangement {
    var a = self
    a.along = axes
    return a
  }
  public var defaultViewProperties: ViewProperties { ViewProperties() }
  public mutating func setViewProperties(_ properties: ViewProperties, for placement: UIArrangementViewController.ViewPlacement) { self.properties[placement] = properties }
  @MainActor var object: __UIArrangement {
    let a = __UISplitArrangement()
    a.axes = along
    for (placement, from) in properties {
      let p = __UISplitArrangementViewProperties()
      (p.width, p.height, p.layoutPriority) = (from.width.object, from.height.object, from.layoutPriority)
      a.setViewProperties(p, for: placement.object)
    }
    return a
  }
}

// From right to left, where a layout does not see to it: points of a view that the app names, and the views of the kit.
import Foundation

extension EnvironmentValues {
  /// Documented for UnitPoint: from right to left the origin is the upper right corner, and x counts to the left. `p` as views count, from the left.
  func seen(_ p: UnitPoint) -> UnitPoint { layoutDirection == .rightToLeft ? UnitPoint(x: 1 - p.x, y: p.y) : p }
}

/// Whether some view stands in another direction than what is around it. Until then the kit's own direction, the screen's, is right for all.
nonisolated(unsafe) private(set) var _apxHasDirections = false

extension _ApxNode {
  /// What is below has another direction than before, or than what is around it: all is placed again, which is when the views get theirs (`setFrame`).
  final func directionChanged() { _apxHasDirections = true; forgetPlaces(); sizeChanged(); aroundChanged() }
  /// The same for what stands around single elements of this node, which is not above the node itself: a frame that was set outside of the direction.
  private func aroundChanged() { wrapper?.sizeChanged(); for c in below { c.aroundChanged() } }
  /// A slider, a switch or a view of the app's fills from the side where the text around it begins.
  final func giveDirection(_ v: _ApxView) { if _apxHasDirections { _apxTurn(v, context.environment.layoutDirection) } }
}

extension _ApxGradient.Kind {
  /// As it is painted in a place that the app counts from the right.
  /// UNDOCUMENTED for the angles: that they turn with the x axis, so that the whole gradient is seen in a mirror.
  public func _apxSeen(_ e: EnvironmentValues) -> Self {
    if e.layoutDirection != .rightToLeft { return self }
    switch self {
    case .linear(let a, let b): return .linear(from: e.seen(a), to: e.seen(b))
    case .radial(let c, let a, let b): return .radial(center: e.seen(c), from: a, to: b)
    case .angular(let c, let a, let b): return .angular(center: e.seen(c), from: .pi - a, to: .pi - b)
    case .elliptical(let c, let a, let b): return .elliptical(center: e.seen(c), from: a, to: b)
    }
  }
}

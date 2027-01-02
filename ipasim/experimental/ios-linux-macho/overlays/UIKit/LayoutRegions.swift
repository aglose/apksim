@_exported import UIKit

extension UIView {
  /// A part of a view to lay things out in: its margins, the safe area, or where a bar goes.
  @MainActor public struct LayoutRegion {
    public enum AdaptivityAxis: Hashable, Sendable { case horizontal, vertical }
    let object: __UIViewLayoutRegion
    static func axis(_ a: AdaptivityAxis?) -> __UIViewLayoutRegionAdaptivityAxis {
      switch a {
      case .horizontal?: return .horizontal
      case .vertical?: return .vertical
      case nil: return .none
      }
    }
    public static func bar(onEdge edge: UIRectEdge) -> LayoutRegion { LayoutRegion(object: __UIViewLayoutRegion(forBarOn: edge)) }
    public static func bar(onEdge edge: UIRectEdge, extent: CGFloat) -> LayoutRegion { LayoutRegion(object: __UIViewLayoutRegion(forBarOn: edge, extent: extent)) }
    public static func bar(onEdge edge: NSDirectionalRectEdge) -> LayoutRegion { LayoutRegion(object: __UIViewLayoutRegion(forBarOnDirectionalEdge: edge)) }
    public static func bar(onEdge edge: NSDirectionalRectEdge, extent: CGFloat) -> LayoutRegion { LayoutRegion(object: __UIViewLayoutRegion(forBarOnDirectionalEdge: edge, extent: extent)) }
    public static func margins(cornerAdaptation: AdaptivityAxis? = nil) -> LayoutRegion { LayoutRegion(object: .marginsLayoutRegion(withCornerAdaptation: axis(cornerAdaptation))) }
    public static func readableContent(cornerAdaptation: AdaptivityAxis? = nil) -> LayoutRegion { LayoutRegion(object: .readableContentLayoutRegion(withCornerAdaptation: axis(cornerAdaptation))) }
    public static func safeArea(cornerAdaptation: AdaptivityAxis? = nil) -> LayoutRegion { LayoutRegion(object: .safeAreaLayoutRegion(withCornerAdaptation: axis(cornerAdaptation))) }
  }
  @nonobjc public func layoutGuide(for region: LayoutRegion) -> UILayoutGuide { __layoutGuide(for: region.object) }
  @nonobjc public func edgeInsets(for region: LayoutRegion) -> UIEdgeInsets { __edgeInsets(for: region.object) }
  @nonobjc public func directionalEdgeInsets(for region: LayoutRegion) -> NSDirectionalEdgeInsets { __directionalEdgeInsets(for: region.object) }
}

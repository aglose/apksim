// Shapes with four corners, and one whose corners follow those of the container that it stands in.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public protocol RoundedRectangularShape: InsettableShape {
  /// `size` as far as it is known.
  func corners(in size: CGSize?) -> Corners?
}
extension RoundedRectangularShape { public typealias Corners = RoundedRectangularShapeCorners }
private func half(_ z: CGSize?) -> RoundedRectangularShapeCorners? { z.map { .fixed(min($0.width, $0.height) / 2) } }
extension Rectangle: RoundedRectangularShape { public func corners(in size: CGSize?) -> Corners? { .fixed(0) } }
extension Circle: RoundedRectangularShape { public func corners(in size: CGSize?) -> Corners? { half(size) } }
extension Capsule: RoundedRectangularShape { public func corners(in size: CGSize?) -> Corners? { half(size) } }
extension RoundedRectangle: RoundedRectangularShape { public func corners(in size: CGSize?) -> Corners? { .fixed(min(cornerSize.width, cornerSize.height)) } }
extension UnevenRoundedRectangle: RoundedRectangularShape {
  public func corners(in size: CGSize?) -> Corners? { Corners(topLeading: .fixed(cornerRadii.topLeading), topTrailing: .fixed(cornerRadii.topTrailing), bottomLeading: .fixed(cornerRadii.bottomLeading), bottomTrailing: .fixed(cornerRadii.bottomTrailing)) }
}
extension RectangleCornerRadii {
  public subscript(corner: Edge.Corner) -> CGFloat {
    switch corner { case .topLeading: topLeading; case .topTrailing: topTrailing; case .bottomLeading: bottomLeading; case .bottomTrailing: bottomTrailing }
  }
}

public struct ConcentricRectangle: Shape {
  var styles: RoundedRectangularShapeCorners
  /// Groups of corners that all get the largest radius of the group.
  var same: [Edge.Corner.Set] = []
  init(_ s: RoundedRectangularShapeCorners, _ e: [Edge.Corner.Set] = []) { styles = s; same = e }
  public init() { self.init(.concentric) }
  public init(corners: Edge.Corner.Style, isUniform: Bool = false) { self.init(.init(all: corners), isUniform ? [.all] : []) }
  public init(topLeadingCorner: Edge.Corner.Style = .concentric, topTrailingCorner: Edge.Corner.Style = .concentric, bottomLeadingCorner: Edge.Corner.Style = .concentric, bottomTrailingCorner: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: topLeadingCorner, topTrailing: topTrailingCorner, bottomLeading: bottomLeadingCorner, bottomTrailing: bottomTrailingCorner))
  }
  public init(uniformTopCorners: Edge.Corner.Style = .concentric, uniformBottomCorners: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: uniformTopCorners, topTrailing: uniformTopCorners, bottomLeading: uniformBottomCorners, bottomTrailing: uniformBottomCorners), [.top, .bottom])
  }
  public init(uniformLeadingCorners: Edge.Corner.Style = .concentric, uniformTrailingCorners: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: uniformLeadingCorners, topTrailing: uniformTrailingCorners, bottomLeading: uniformLeadingCorners, bottomTrailing: uniformTrailingCorners), [.leading, .trailing])
  }
  public init(uniformTopCorners: Edge.Corner.Style = .concentric, bottomLeadingCorner: Edge.Corner.Style = .concentric, bottomTrailingCorner: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: uniformTopCorners, topTrailing: uniformTopCorners, bottomLeading: bottomLeadingCorner, bottomTrailing: bottomTrailingCorner), [.top])
  }
  public init(uniformBottomCorners: Edge.Corner.Style = .concentric, topLeadingCorner: Edge.Corner.Style = .concentric, topTrailingCorner: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: topLeadingCorner, topTrailing: topTrailingCorner, bottomLeading: uniformBottomCorners, bottomTrailing: uniformBottomCorners), [.bottom])
  }
  public init(uniformLeadingCorners: Edge.Corner.Style = .concentric, topTrailingCorner: Edge.Corner.Style = .concentric, bottomTrailingCorner: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: uniformLeadingCorners, topTrailing: topTrailingCorner, bottomLeading: uniformLeadingCorners, bottomTrailing: bottomTrailingCorner), [.leading])
  }
  public init(uniformTrailingCorners: Edge.Corner.Style = .concentric, topLeadingCorner: Edge.Corner.Style = .concentric, bottomLeadingCorner: Edge.Corner.Style = .concentric) {
    self.init(.init(topLeading: topLeadingCorner, topTrailing: uniformTrailingCorners, bottomLeading: bottomLeadingCorner, bottomTrailing: uniformTrailingCorners), [.trailing])
  }
  public var animatableData: RoundedRectangularShapeCorners.AnimatableData { get { styles.animatableData } set { styles.animatableData = newValue } }

  /// UNDOCUMENTED: in no container, or where the place is not known, a concentric corner has its minimum.
  func radii(in r: CGRect, at n: _ApxNode?) -> RectangleCornerRadii {
    let around = n.flatMap { n in n.placeInHost.flatMap { own in n.context.environment.containerShape.map { ($0, r.offsetBy(dx: own.minX, dy: own.minY), n) } } }
    var out = Edge.Corner.allCases.map { k -> CGFloat in
      let a = around.flatMap { $0.0.corner(k, of: $0.1, at: $0.2) }
      return styles[k].resolved(around: a?.radius, away: a?.away ?? 0)
    }
    for g in same {
      let own = Edge.Corner.allCases.filter(g.contains).map { Int($0.rawValue) }, most = own.map { out[$0] }.max() ?? 0
      for i in own { out[i] = most }
    }
    return RectangleCornerRadii(topLeading: out[0], bottomLeading: out[2], bottomTrailing: out[3], topTrailing: out[1])
  }
  public func path(in rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadii: radii(in: rect, at: nil)) }
}
extension ConcentricRectangle: _ApxPlacedShape { func path(in r: CGRect, at n: _ApxNode) -> Path { Path(roundedRect: r, cornerRadii: radii(in: r, at: n)) } }
extension Shape where Self == ConcentricRectangle {
  @inlinable public static func rect(corners: Edge.Corner.Style, isUniform: Bool = false) -> ConcentricRectangle { ConcentricRectangle(corners: corners, isUniform: isUniform) }
  @inlinable public static func rect(topLeadingCorner: Edge.Corner.Style, topTrailingCorner: Edge.Corner.Style, bottomLeadingCorner: Edge.Corner.Style, bottomTrailingCorner: Edge.Corner.Style) -> ConcentricRectangle {
    ConcentricRectangle(topLeadingCorner: topLeadingCorner, topTrailingCorner: topTrailingCorner, bottomLeadingCorner: bottomLeadingCorner, bottomTrailingCorner: bottomTrailingCorner)
  }
  @inlinable public static func rect(uniformTopCorners: Edge.Corner.Style, uniformBottomCorners: Edge.Corner.Style) -> ConcentricRectangle { ConcentricRectangle(uniformTopCorners: uniformTopCorners, uniformBottomCorners: uniformBottomCorners) }
  @inlinable public static func rect(uniformLeadingCorners: Edge.Corner.Style, uniformTrailingCorners: Edge.Corner.Style) -> ConcentricRectangle { ConcentricRectangle(uniformLeadingCorners: uniformLeadingCorners, uniformTrailingCorners: uniformTrailingCorners) }
  @inlinable public static func rect(uniformTopCorners: Edge.Corner.Style, bottomLeadingCorner: Edge.Corner.Style, bottomTrailingCorner: Edge.Corner.Style) -> ConcentricRectangle {
    ConcentricRectangle(uniformTopCorners: uniformTopCorners, bottomLeadingCorner: bottomLeadingCorner, bottomTrailingCorner: bottomTrailingCorner)
  }
  @inlinable public static func rect(uniformBottomCorners: Edge.Corner.Style, topLeadingCorner: Edge.Corner.Style, topTrailingCorner: Edge.Corner.Style) -> ConcentricRectangle {
    ConcentricRectangle(uniformBottomCorners: uniformBottomCorners, topLeadingCorner: topLeadingCorner, topTrailingCorner: topTrailingCorner)
  }
  @inlinable public static func rect(uniformLeadingCorners: Edge.Corner.Style, topTrailingCorner: Edge.Corner.Style, bottomTrailingCorner: Edge.Corner.Style) -> ConcentricRectangle {
    ConcentricRectangle(uniformLeadingCorners: uniformLeadingCorners, topTrailingCorner: topTrailingCorner, bottomTrailingCorner: bottomTrailingCorner)
  }
  @inlinable public static func rect(uniformTrailingCorners: Edge.Corner.Style, topLeadingCorner: Edge.Corner.Style, bottomLeadingCorner: Edge.Corner.Style) -> ConcentricRectangle {
    ConcentricRectangle(uniformTrailingCorners: uniformTrailingCorners, topLeadingCorner: topLeadingCorner, bottomLeadingCorner: bottomLeadingCorner)
  }
}

extension _ApxContainerShape {
  /// The radius of the container at a corner, and how far that corner is from the one of `own`, both in the coordinates of the host.
  /// UNDOCUMENTED: of the two directions the larger distance counts.
  func corner(_ k: Edge.Corner, of own: CGRect, at n: _ApxNode) -> (radius: CGFloat, away: CGFloat)? {
    guard let node, let all = node.placeInHost, let styles = corners?(all.size) else { return nil }
    let rtl = n.context.environment.layoutDirection == .rightToLeft
    let isLeft = (k == .topLeading || k == .bottomLeading) != rtl, isTop = k == .topLeading || k == .topTrailing
    let x = isLeft ? own.minX - all.minX : all.maxX - own.maxX, y = isTop ? own.minY - all.minY : all.maxY - own.maxY
    // A container can be concentric to the one around it.
    let around = styles[k].isConcentric ? node.context.environment.containerShape?.corner(k, of: all, at: node) : nil
    return (styles[k].resolved(around: around?.radius, away: around?.away ?? 0), max(0, x, y))
  }
}
extension View {
  @inlinable nonisolated public func containerShape(_ shape: some RoundedRectangularShape) -> some View { modifier(_ContainerRoundedRectangularShapeModifier(shape: shape)) }
}
#endif

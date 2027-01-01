// The corners of a rectangle: which, how round, and how far something covers them.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension Edge {
  public enum Corner: Int8, CaseIterable, Sendable, CustomDebugStringConvertible {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
    public var debugDescription: String { switch self { case .topLeading: "topLeading"; case .topTrailing: "topTrailing"; case .bottomLeading: "bottomLeading"; case .bottomTrailing: "bottomTrailing" } }

    public struct Set: OptionSet, Hashable, Sendable, CustomDebugStringConvertible {
      public typealias Element = Edge.Corner.Set
      public let rawValue: Int8
      public init(rawValue: Int8) { self.rawValue = rawValue }
      public init(_ corner: Edge.Corner) { rawValue = 1 << corner.rawValue }
      public func contains(_ corner: Edge.Corner) -> Bool { rawValue & 1 << corner.rawValue != 0 }
      public static let topLeading = Set(.topLeading), topTrailing = Set(.topTrailing), bottomLeading = Set(.bottomLeading), bottomTrailing = Set(.bottomTrailing)
      public static let none: Set = [], all: Set = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
      public static let top: Set = [.topLeading, .topTrailing], bottom: Set = [.bottomLeading, .bottomTrailing]
      public static let leading: Set = [.topLeading, .bottomLeading], trailing: Set = [.topTrailing, .bottomTrailing]
      public var debugDescription: String { "[" + Edge.Corner.allCases.filter(contains).map(\.debugDescription).joined(separator: ", ") + "]" }
    }

    /// A radius, or what a radius around it leaves: that one less the distance between the two corners, but `minimum` at least.
    public struct Style: Hashable, Sendable, Animatable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
      public typealias FloatLiteralType = Double
      public typealias IntegerLiteralType = Int
      var radius: CGFloat, isConcentric = false
      public static func fixed(_ radius: CGFloat) -> Style { Style(radius: radius) }
      public static var concentric: Style { concentric(minimum: nil) }
      /// UNDOCUMENTED: a minimum that is concentric itself is its own minimum.
      public static func concentric(minimum: Style? = nil) -> Style { Style(radius: minimum?.radius ?? 0, isConcentric: true) }
      init(radius: CGFloat, isConcentric: Bool = false) { self.radius = max(0, radius); self.isConcentric = isConcentric }
      public init(floatLiteral value: Double) { self.init(radius: CGFloat(value)) }
      public init(integerLiteral value: Int) { self.init(radius: CGFloat(value)) }
      public var animatableData: CGFloat { get { radius } set { radius = max(0, newValue) } }
      /// `around`: the radius of the container's corner; `away`: how far that is.
      func resolved(around: CGFloat?, away: CGFloat) -> CGFloat { isConcentric ? max(radius, (around ?? 0) - max(0, away)) : radius }
    }
  }
}

public struct RoundedRectangularShapeCorners: Hashable, Sendable, Animatable {
  public var topLeading: Edge.Corner.Style, topTrailing: Edge.Corner.Style, bottomLeading: Edge.Corner.Style, bottomTrailing: Edge.Corner.Style
  public init(topLeading: Edge.Corner.Style = 0, topTrailing: Edge.Corner.Style = 0, bottomLeading: Edge.Corner.Style = 0, bottomTrailing: Edge.Corner.Style = 0) {
    self.topLeading = topLeading; self.topTrailing = topTrailing; self.bottomLeading = bottomLeading; self.bottomTrailing = bottomTrailing
  }
  public init(all: Edge.Corner.Style) { self.init(topLeading: all, topTrailing: all, bottomLeading: all, bottomTrailing: all) }
  public static func fixed(_ radius: CGFloat) -> RoundedRectangularShapeCorners { Self(all: .fixed(radius)) }
  public static var concentric: RoundedRectangularShapeCorners { Self(all: .concentric) }
  public static func concentric(minimum: Edge.Corner.Style? = nil) -> RoundedRectangularShapeCorners { Self(all: .concentric(minimum: minimum)) }
  public subscript(corner: Edge.Corner) -> Edge.Corner.Style {
    switch corner { case .topLeading: topLeading; case .topTrailing: topTrailing; case .bottomLeading: bottomLeading; case .bottomTrailing: bottomTrailing }
  }
  public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(.init(topLeading.radius, topTrailing.radius), .init(bottomLeading.radius, bottomTrailing.radius)) }
    set { topLeading.animatableData = newValue.first.first; topTrailing.animatableData = newValue.first.second; bottomLeading.animatableData = newValue.second.first; bottomTrailing.animatableData = newValue.second.second }
  }
}

@frozen public struct RectangleCornerInsets: Hashable, Sendable {                    // LAYOUT: guess
  public var topLeading: CGSize, topTrailing: CGSize, bottomLeading: CGSize, bottomTrailing: CGSize
  public init() { self.init(topLeading: .zero, topTrailing: .zero, bottomLeading: .zero, bottomTrailing: .zero) }
  public init(topLeading: CGSize, topTrailing: CGSize, bottomLeading: CGSize, bottomTrailing: CGSize) {
    self.topLeading = topLeading; self.topTrailing = topTrailing; self.bottomLeading = bottomLeading; self.bottomTrailing = bottomTrailing
  }
  public static func == (a: Self, b: Self) -> Bool { a.topLeading == b.topLeading && a.topTrailing == b.topTrailing && a.bottomLeading == b.bottomLeading && a.bottomTrailing == b.bottomTrailing }
  public func hash(into h: inout Hasher) { for z in [topLeading, topTrailing, bottomLeading, bottomTrailing] { h.combine(z.width); h.combine(z.height) } }
}
#if canImport(CoreGraphics)
extension RectangleCornerInsets: BitwiseCopyable {}
#endif
extension EdgeInsets {
  /// More at each of `edges` by the larger of what its two corners take there, as documented.
  public func inset(by corners: RectangleCornerInsets, edges: Edge.Set = .all) -> EdgeInsets {
    var i = self
    if edges.contains(.top) { i.top += max(corners.topLeading.height, corners.topTrailing.height) }
    if edges.contains(.bottom) { i.bottom += max(corners.bottomLeading.height, corners.bottomTrailing.height) }
    if edges.contains(.leading) { i.leading += max(corners.topLeading.width, corners.bottomLeading.width) }
    if edges.contains(.trailing) { i.trailing += max(corners.topTrailing.width, corners.bottomTrailing.width) }
    return i
  }
}
/// Nothing of the system covers a corner of the one window here, and its corners are square: as documented for a window that fills the screen.
extension GeometryProxy { public var containerCornerInsets: RectangleCornerInsets { RectangleCornerInsets() } }
extension View {
  /// Moves nothing where no corner is covered.
  nonisolated public func containerCornerOffset(_ edges: Edge.Set, sizeToFit: Bool = false) -> some View { modifier(EmptyModifier()) }
}

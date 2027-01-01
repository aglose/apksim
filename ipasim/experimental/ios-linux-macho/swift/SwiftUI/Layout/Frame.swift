// Padding and frames.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@frozen public struct _PaddingLayout: ViewModifier, Animatable {                 // LAYOUT: probed
  public typealias Body = Never
  public var edges: Edge.Set
  public var insets: EdgeInsets?
  @inlinable public init(edges: Edge.Set = .all, insets: EdgeInsets?) { self.edges = edges; self.insets = insets }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let i = m.insets ?? EdgeInsets(_all: 16)                   // UNDOCUMENTED: "a system-specific amount"
    func on(_ e: Edge.Set, _ v: CGFloat) -> CGFloat { m.edges.contains(e) ? v : 0 }
    return _ApxLayoutWrapper.make(_ApxPadding(insets: EdgeInsets(top: on(.top, i.top), leading: on(.leading, i.leading), bottom: on(.bottom, i.bottom), trailing: on(.trailing, i.trailing))), c, old, cx)
  }
}
struct _ApxPadding: Layout {
  var insets: EdgeInsets
  private func less(_ p: ProposedViewSize) -> ProposedViewSize {
    ProposedViewSize(width: p.width.map { max(0, $0 - insets.leading - insets.trailing) }, height: p.height.map { max(0, $0 - insets.top - insets.bottom) })
  }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    let z = s[0].sizeThatFits(less(p))
    return CGSize(width: max(0, z.width + insets.leading + insets.trailing), height: max(0, z.height + insets.top + insets.bottom))
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    s[0].place(at: CGPoint(x: b.origin.x + insets.leading, y: b.origin.y + insets.top), proposal: less(p))
  }
}

@frozen public struct _FrameLayout: ViewModifier, Animatable {                   // LAYOUT: probed
  public typealias Body = Never
  let width: CGFloat?
  let height: CGFloat?
  let alignment: Alignment
  @usableFromInline init(width: CGFloat?, height: CGFloat?, alignment: Alignment) { self.width = width; self.height = height; self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxLayoutWrapper.make(_ApxFixedFrame(width: m.width, height: m.height, alignment: m.alignment), c, old, cx)
  }
}
struct _ApxFixedFrame: Layout {
  var width: CGFloat?, height: CGFloat?, alignment: Alignment
  private func inside(_ p: ProposedViewSize) -> ProposedViewSize { ProposedViewSize(width: width ?? p.width, height: height ?? p.height) }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    if let width, let height { return CGSize(width: width, height: height) }
    let z = s[0].sizeThatFits(inside(p))
    return CGSize(width: width ?? z.width, height: height ?? z.height)
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    let ask = inside(p), at = alignment.origin(of: s[0].dimensions(in: ask), in: b.size)
    s[0].place(at: CGPoint(x: b.origin.x + at.x, y: b.origin.y + at.y), proposal: ask)
  }
}

@frozen public struct _FlexFrameLayout: ViewModifier, Animatable {               // LAYOUT: probed
  public typealias Body = Never
  let minWidth: CGFloat?
  let idealWidth: CGFloat?
  let maxWidth: CGFloat?
  let minHeight: CGFloat?
  let idealHeight: CGFloat?
  let maxHeight: CGFloat?
  let alignment: Alignment
  @usableFromInline init(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment) {
    self.minWidth = minWidth; self.idealWidth = idealWidth; self.maxWidth = maxWidth
    self.minHeight = minHeight; self.idealHeight = idealHeight; self.maxHeight = maxHeight; self.alignment = alignment
  }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxLayoutWrapper.make(_ApxFlexibleFrame(width: .init(least: m.minWidth, ideal: m.idealWidth, most: m.maxWidth), height: .init(least: m.minHeight, ideal: m.idealHeight, most: m.maxHeight), alignment: m.alignment), c, old, cx)
  }
}
struct _ApxFlexibleFrame: Layout {
  struct Side: Equatable {
    var least: CGFloat?, ideal: CGFloat?, most: CGFloat?
    func clamp(_ v: CGFloat) -> CGFloat { max(least ?? -.infinity, min(v, most ?? .infinity)) }
    func ask(_ p: CGFloat?) -> CGFloat? { (p ?? ideal).map(clamp) }
    /// As the documentation of `frame(minWidth:...)` has it: with both limits what was proposed, clamped; with one of them that too
    /// where the content is on the other side of it; else the content's own.
    func size(_ p: CGFloat?, _ content: CGFloat) -> CGFloat {
      guard let p = p ?? ideal else { return clamp(content) }
      if least != nil && most != nil { return clamp(p) }
      if least != nil && p < content { return clamp(p) }
      if most != nil && p > content { return clamp(p) }
      return clamp(content)
    }
  }
  var width: Side, height: Side, alignment: Alignment
  private func inside(_ p: ProposedViewSize) -> ProposedViewSize { ProposedViewSize(width: width.ask(p.width), height: height.ask(p.height)) }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    let z = s[0].sizeThatFits(inside(p))
    return CGSize(width: width.size(p.width, z.width), height: height.size(p.height, z.height))
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    let ask = inside(p), at = alignment.origin(of: s[0].dimensions(in: ask), in: b.size)
    s[0].place(at: CGPoint(x: b.origin.x + at.x, y: b.origin.y + at.y), proposal: ask)
  }
}

extension View {
  @inlinable nonisolated public func padding(_ insets: EdgeInsets) -> some View { modifier(_PaddingLayout(insets: insets)) }
  @inlinable nonisolated public func padding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View {
    modifier(_PaddingLayout(edges: edges, insets: length.map { EdgeInsets(_all: $0) }))
  }
  @inlinable nonisolated public func padding(_ length: CGFloat) -> some View { padding(.all, length) }
  /// UNDOCUMENTED: how much it is. On a phone the content of a window stands 16 from its edge.
  nonisolated public func scenePadding(_ edges: Edge.Set = .all) -> some View { padding(edges, 16) }
  nonisolated public func scenePadding(_ padding: ScenePadding, edges: Edge.Set = .all) -> some View { self.padding(edges, padding.isMinimum ? 0 : 16) }
  @inlinable nonisolated public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View {
    modifier(_FrameLayout(width: width, height: height, alignment: alignment))
  }
  @available(*, deprecated, message: "Please pass one or more parameters.")
  @inlinable nonisolated public func frame() -> some View { frame(width: nil, height: nil, alignment: .center) }
  @inlinable nonisolated public func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil,
                                           maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View {
    modifier(_FlexFrameLayout(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth, minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight, alignment: alignment))
  }
}

public struct ScenePadding: Equatable, Sendable {
  let isMinimum: Bool
  public static let minimum = ScenePadding(isMinimum: true)
  public static let navigationBar = ScenePadding(isMinimum: false)
}

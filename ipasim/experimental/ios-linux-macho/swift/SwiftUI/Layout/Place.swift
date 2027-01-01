// Modifiers that move a view or change what it is offered: offset, position, fixedSize, aspectRatio, containerRelativeFrame, alignmentGuide;
// and the small views ViewThatFits and Divider.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Moves what is seen and touched; for the layout and its guides the view stays where it is. UNDOCUMENTED: from right to left too a positive x is to the right.
final class _ApxOffsetWrapper: _ApxWrapper {
  var offset = CGSize.zero
  override func arrange(_ r: CGRect) { inside.place(r.offsetBy(dx: offset.width, dy: offset.height), asked) }
}
@frozen public struct _OffsetEffect: ViewModifier, Animatable {                  // LAYOUT: probed
  public typealias Body = Never
  public var offset: CGSize
  @inlinable public init(offset: CGSize) { self.offset = offset }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxOffsetWrapper>.make(m, c, old, cx, new: { _ApxOffsetWrapper($0, $1) }, tune: { w, m in if w.offset != m.offset { w.offset = m.offset; w.sizeChanged() } })
  }
}

@frozen public struct _PositionLayout: ViewModifier, Animatable {                // LAYOUT: probed
  public typealias Body = Never
  public var position: CGPoint
  @inlinable public init(position: CGPoint) { self.position = position }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutWrapper.make(_ApxPosition(at: m.position), c, old, cx) }
}
/// Takes all the room, and puts the middle of the view at a point of it: "in its parent's coordinate space", which is as on the screen (a GeometryProxy and the
/// place of a gesture have their points from there).
struct _ApxPosition: Layout, _ApxAsSeen {
  var at: CGPoint
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    if let w = p.width, let h = p.height { return CGSize(width: w, height: h) }
    return p.replacingUnspecifiedDimensions(by: s[0].sizeThatFits(p))
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    s[0].place(at: CGPoint(x: b.minX + at.x, y: b.minY + at.y), anchor: .center, proposal: p)
  }
}

@frozen public struct _FixedSizeLayout: ViewModifier, Animatable {               // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var horizontal: Bool
  @usableFromInline var vertical: Bool
  @inlinable public init(horizontal: Bool = true, vertical: Bool = true) { self.horizontal = horizontal; self.vertical = vertical }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutWrapper.make(_ApxFixedSize(horizontal: m.horizontal, vertical: m.vertical), c, old, cx) }
}
/// Its ideal size, whatever is offered.
struct _ApxFixedSize: Layout {
  var horizontal: Bool, vertical: Bool
  private func ideal(_ p: ProposedViewSize) -> ProposedViewSize { ProposedViewSize(width: horizontal ? nil : p.width, height: vertical ? nil : p.height) }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { s[0].sizeThatFits(ideal(p)) }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { s[0].place(at: b.origin, proposal: ideal(p)) }
}

@frozen public enum ContentMode: Hashable, CaseIterable, Sendable { case fit, fill }
@frozen public struct _AspectRatioLayout: ViewModifier, Animatable {             // LAYOUT: probed
  public typealias Body = Never
  public var aspectRatio: CGFloat?
  public var contentMode: ContentMode
  @inlinable public init(aspectRatio: CGFloat?, contentMode: ContentMode) { self.aspectRatio = aspectRatio; self.contentMode = contentMode }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutWrapper.make(_ApxAspectRatio(ratio: m.aspectRatio, fills: m.contentMode == .fill), c, old, cx) }
}
/// Offers its view the largest size of a shape that fits into what it is offered, or the smallest that fills it.
struct _ApxAspectRatio: Layout {
  var ratio: CGFloat?, fills: Bool
  private func inside(_ p: ProposedViewSize, _ s: Subviews) -> ProposedViewSize {
    var r = ratio ?? 0
    if ratio == nil { let z = s[0].sizeThatFits(.unspecified); r = z.height > 0 ? z.width / z.height : 0 }
    if !(r.isFinite && r > 0) { return p }
    switch (p.width, p.height) {
    case (nil, nil): return p
    case (let w?, nil): return ProposedViewSize(width: w, height: w / r)
    case (nil, let h?): return ProposedViewSize(width: h * r, height: h)
    case (let w?, let h?):
      if !w.isFinite && !h.isFinite { return p }
      return (w < h * r) != fills ? ProposedViewSize(width: w, height: w / r) : ProposedViewSize(width: h * r, height: h)
    }
  }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { s[0].sizeThatFits(inside(p, s)) }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { s[0].place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: inside(p, s)) }
}

// MARK: Beside the size of a container

/// As large as the scroll view that it stands in, or a part of that; outside of one as the window's safe area.
final class _ApxRelativeFrame: _ApxWrapper, _ApxLazy {
  var axes: Axis.Set = [], alignment = Alignment.center, length: (CGFloat, Axis) -> CGFloat = { v, _ in v }
  private var last: CGSize?
  private var container: CGSize { scroller?.roomSize ?? context.host.bounds().size }
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); cx.host.lazies[ObjectIdentifier(self)] = self }
  override func end() { if isAlive { context.host.lazies[ObjectIdentifier(self)] = nil }; super.end() }
  func look() { if last != nil && last != container { last = nil; sizeChanged() } }
  private func ask(_ p: ProposedViewSize) -> ProposedViewSize {
    let z = container
    last = z
    return ProposedViewSize(width: axes.contains(.horizontal) ? max(0, length(z.width, .horizontal)) : p.width, height: axes.contains(.vertical) ? max(0, length(z.height, .vertical)) : p.height)
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let a = ask(p), z = inside.size(a)
    return CGSize(width: axes.contains(.horizontal) ? a.width! : z.width, height: axes.contains(.vertical) ? a.height! : z.height)
  }
  override func arrange(_ r: CGRect) {
    let a = ask(asked), d = ViewDimensions(node: inside, size: inside.size(a))
    var at = alignment.origin(of: d, in: r.size)
    if context.environment.layoutDirection == .rightToLeft { at.x = r.width - at.x - d.width }
    inside.place(CGRect(x: r.minX + at.x, y: r.minY + at.y, width: d.width, height: d.height), a)
  }
}
struct _ApxRelativeFrameModifier: ViewModifier {
  typealias Body = Never
  var axes: Axis.Set, alignment: Alignment, length: (CGFloat, Axis) -> CGFloat
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxRelativeFrame>.make(m, c, old, cx, new: { _ApxRelativeFrame($0, $1) }, tune: { w, m in w.axes = m.axes; w.alignment = m.alignment; w.length = m.length; w.sizeChanged() })
  }
}

// MARK: Guides

@frozen public struct _AlignmentWritingModifier: ViewModifier {                  // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline let key: Int
  @usableFromInline let computeValue: (ViewDimensions) -> CGFloat
  @usableFromInline init(key: Int, computeValue: @escaping (ViewDimensions) -> CGFloat) { self.key = key; self.computeValue = computeValue }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxGuideWrapper>.make(m, c, old, cx, new: { _ApxGuideWrapper($0, $1) }, tune: { w, m in w.key = _ApxAlignmentKey(bits: UInt(bitPattern: m.key)); w.compute = m.computeValue; w.sizeChanged() })
  }
}
final class _ApxGuideWrapper: _ApxWrapper {
  var key: _ApxAlignmentKey?, compute: (ViewDimensions) -> CGFloat = { _ in 0 }
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    let mine: Bool
    switch k {
    case .horizontal(let id): mine = !key!.isVertical && key!.id == id
    case .vertical(let id): mine = key!.isVertical && key!.id == id
    }
    return mine ? _apxTracking(self) { compute(ViewDimensions(node: inside, size: d.size)) } : inside.guide(k, d)
  }
  /// What the closure read has changed.
  override func update() { sizeChanged() }
}

extension View {
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { modifier(_OffsetEffect(offset: CGSize(width: x, height: y))) }
  @inlinable nonisolated public func offset(_ offset: CGSize) -> some View { modifier(_OffsetEffect(offset: offset)) }
  public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { modifier(_PositionLayout(position: CGPoint(x: x, y: y))) }
  @inlinable nonisolated public func position(_ position: CGPoint) -> some View { modifier(_PositionLayout(position: position)) }
  public func fixedSize(horizontal: Bool = true, vertical: Bool = true) -> some View { modifier(_FixedSizeLayout(horizontal: horizontal, vertical: vertical)) }
  nonisolated public func fixedSize() -> some View { fixedSize(horizontal: true, vertical: true) }
  @inlinable nonisolated public func aspectRatio(_ aspectRatio: CGFloat? = nil, contentMode: ContentMode) -> some View { modifier(_AspectRatioLayout(aspectRatio: aspectRatio, contentMode: contentMode)) }
  @inlinable nonisolated public func aspectRatio(_ aspectRatio: CGSize, contentMode: ContentMode) -> some View { self.aspectRatio(aspectRatio.width / aspectRatio.height, contentMode: contentMode) }
  @inlinable nonisolated public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
  @inlinable nonisolated public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }
  @inlinable nonisolated public func alignmentGuide(_ g: HorizontalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View { modifier(_AlignmentWritingModifier(key: g._apxKey, computeValue: computeValue)) }
  @inlinable nonisolated public func alignmentGuide(_ g: VerticalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View { modifier(_AlignmentWritingModifier(key: g._apxKey, computeValue: computeValue)) }
  public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center) -> some View { modifier(_ApxRelativeFrameModifier(axes: axes, alignment: alignment) { v, _ in v }) }
  public func containerRelativeFrame(_ axes: Axis.Set, count: Int = 1, span: Int = 1, spacing: CGFloat, alignment: Alignment = .center) -> some View {
    modifier(_ApxRelativeFrameModifier(axes: axes, alignment: alignment) { v, _ in (v - spacing * CGFloat(count - 1)) / CGFloat(max(1, count)) * CGFloat(span) + spacing * CGFloat(span - 1) })
  }
  nonisolated public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center, _ length: @escaping (CGFloat, Axis) -> CGFloat) -> some View {
    modifier(_ApxRelativeFrameModifier(axes: axes, alignment: alignment, length: length))
  }
}

// MARK: ViewThatFits

/// The first of its views whose ideal size fits into what is offered, else the last one. The others are kept, unseen: they do not appear.
public struct ViewThatFits<Content: View>: View {
  public typealias Body = Never
  var axes: Axis.Set, content: Content
  public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content) { self.axes = axes; self.content = content() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxFittingNode ?? _ApxFittingNode(cx)
    n.context = cx
    if n.axes != v.axes { n.axes = v.axes; n.sizeChanged() }
    n.only(v.content, cx.inside); return n
  }
}
final class _ApxFittingNode: _ApxNode {
  var axes: Axis.Set = []
  private weak var shown: _ApxNode?                          // it may go while nobody lays this out
  override var elements: [_ApxNode] { [self] }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  override var drawn: [_ApxNode] { if let shown, shown.isAlive { return [shown] }; return [] }
  private func choice(_ p: ProposedViewSize) -> _ApxNode? {
    let e = children.flatMap(\.elements), ideal = ProposedViewSize(width: axes.contains(.horizontal) ? nil : p.width, height: axes.contains(.vertical) ? nil : p.height)
    return e.dropLast().first { n in
      let z = n.size(ideal)
      return (!axes.contains(.horizontal) || z.width <= p.width ?? .infinity) && (!axes.contains(.vertical) || z.height <= p.height ?? .infinity)
    } ?? e.last
  }
  override func measure(_ p: ProposedViewSize) -> CGSize { choice(p)?.size(p) ?? .zero }
  override func arrange(_ r: CGRect) {
    let n = choice(asked)
    if n !== shown {
      shown = n; context.host.viewsChanged(viewAbove)
      for e in children.flatMap(\.elements) { _ApxAppearanceNode.show(e === n, around: e, upTo: self) }
    }
    n?.place(r, asked)
  }
  private var viewAbove: _ApxNode? { var n = above; while let x = n, x.view == nil { n = x.above }; return n }
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { shown?.guide(k, d) }
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? { orLater(shown?.preference(k)) }
}

// MARK: Divider

/// A line across the stack that it stands in; elsewhere from left to right.
public struct Divider: View {
  public typealias Body = Never
  nonisolated public init() {}
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { let n = old as? _ApxDividerNode ?? _ApxDividerNode(cx); n.context = cx; return n }
}
final class _ApxDividerNode: _ApxLeaf<_ApxView> {
  init(_ cx: _ApxContext) {
    super.init(_ApxView(), cx)
#if canImport(UIKit)
    ui.backgroundColor = .separator
#else
    ui.text = "-"
#endif
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
#if canImport(UIKit)
    let thin = 1 / max(1, context.environment.displayScale)
#else
    let thin: CGFloat = 1
#endif
    return stackAxis == .horizontal ? CGSize(width: thin, height: p.height ?? 10) : CGSize(width: p.width ?? 10, height: thin)
  }
}
extension _ApxNode {
  /// The direction of the stack that this node stands in; nil: another container.
  var stackAxis: Axis? {
    var n = above
    while let x = n { if let s = x as? _ApxOriented { return s.orientation }; n = x.above }
    return nil
  }
}

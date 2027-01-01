// The safe area: what bars and the like leave of the screen. A tree stands inside of it, and what ignores it reaches out again.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@frozen public struct SafeAreaRegions: OptionSet, Sendable {
  public let rawValue: UInt
  @inlinable public init(rawValue: UInt) { self.rawValue = rawValue }
  public static let all = SafeAreaRegions(rawValue: .max)
  public static let container = SafeAreaRegions(rawValue: 1)
  public static let keyboard = SafeAreaRegions(rawValue: 2)
}
/// A node that takes something of the safe area away from what is inside of it: `safeAreaInset`, `safeAreaPadding`.
protocol _ApxSafeAreaSource: _ApxNode {
  /// The safe area for this node below it, and how far it may go beyond, in the coordinates of the container; nil: what is around holds.
  func safeArea(for below: _ApxNode) -> (safe: CGRect, all: CGRect)?
}
extension _ApxNode {
  /// As `inContainer`, but where the layout has it. UNDOCUMENTED: what `offset` moves keeps the safe area of the place that it was moved from, so that a
  /// page that comes in from below has its whole background all the way.
  func inLayout(_ r: CGRect) -> CGRect {
    var r = r, n = above
    while let x = n {
      if let o = (x as? _ApxOffsetWrapper)?.offset { r = r.offsetBy(dx: -o.width, dy: -o.height) }
      r = x.outward(r); n = x.above
    }
    return r
  }
  /// The safe area at this node and how far it may go beyond, both in the coordinates of the host's container.
  private var safety: (safe: CGRect, all: CGRect) {
    let all = context.host.outside?() ?? context.host.bounds()
    var from = self, n = above
    while let x = n {
      if x is any _ApxScroller { return (all, all) }                          // UNDOCUMENTED: the scroll view has made room for it
      if let s = (x as? any _ApxSafeAreaSource)?.safeArea(for: from) { return s }; from = x; n = x.above
    }
    return (context.host.bounds(), all)
  }
  /// How far something at `r` (in the coordinates that this node is placed in) can go beyond each edge: as far as the safe area is away from the edge of
  /// the screen, where `r` reaches the end of the safe area, else not at all. Left and right as they are on the screen.
  public final func safeAreaInsets(at r: CGRect) -> (top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
    let (safe, all) = safety, r = inLayout(r), near: CGFloat = 0.01
    if safe == all { return (0, 0, 0, 0) }
    return (r.minY <= safe.minY + near ? max(0, safe.minY - all.minY) : 0, r.minX <= safe.minX + near ? max(0, safe.minX - all.minX) : 0,
            r.maxY >= safe.maxY - near ? max(0, all.maxY - safe.maxY) : 0, r.maxX >= safe.maxX - near ? max(0, all.maxX - safe.maxX) : 0)
  }
  /// `r` and the part of the unsafe area beside it: of what the bars take, of what the keyboard does, or both.
  final func reachingOut(_ r: CGRect, _ edges: Edge.Set, _ regions: SafeAreaRegions = .all) -> CGRect {
    var (safe, all) = safety
    let at = inLayout(r), near: CGFloat = 0.01
    if let plain = context.host.withoutKeyboard?(), case let covered = plain.maxY - context.host.bounds().maxY, covered > 0 {
      if !regions.contains(.keyboard) { all.size.height = max(0, safe.maxY - all.minY) } else if !regions.contains(.container) { all = safe; all.size.height += min(covered, max(0, plain.maxY - safe.maxY)) }
    } else if !regions.contains(.container) { return r }
    if edges.isEmpty || safe == all { return r }
    let mirrored = context.environment.layoutDirection == .rightToLeft
    var up: CGFloat = 0, down: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0
    if edges.contains(.top) && at.minY <= safe.minY + near { up = max(0, at.minY - all.minY) }
    if edges.contains(.bottom) && at.maxY >= safe.maxY - near { down = max(0, all.maxY - at.maxY) }
    if edges.contains(mirrored ? .trailing : .leading) && at.minX <= safe.minX + near { left = max(0, at.minX - all.minX) }
    if edges.contains(mirrored ? .leading : .trailing) && at.maxX >= safe.maxX - near { right = max(0, all.maxX - at.maxX) }
    return CGRect(x: r.minX - left, y: r.minY - up, width: r.width + left + right, height: r.height + up + down)
  }
}

/// Has the size of its content in the safe area, and gives the content more where the two meet. UNDOCUMENTED: what does not fill the room it then has
/// stands in the middle of it.
final class _ApxSafeAreaIgnorer: _ApxWrapper {
  var edges: Edge.Set = [], regions = SafeAreaRegions.all
  override func arrange(_ r: CGRect) {
    let all = reachingOut(r, edges, regions)
    if all == r { inside.place(r, asked); return }
    let p = ProposedViewSize(width: asked.width.map { $0 + all.width - r.width } ?? all.width, height: asked.height.map { $0 + all.height - r.height } ?? all.height)
    let z = inside.size(p)
    // Beside an edge that it does not go beyond it stays where it is.
    let x = all.width == r.width ? r.midX : all.midX, y = all.height == r.height ? r.midY : all.midY
    inside.place(CGRect(x: x - z.width / 2, y: y - z.height / 2, width: z.width, height: z.height), p)
  }
  static func make<M, C: View>(_ m: M, _ e: Edge.Set, _ g: SafeAreaRegions, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<M, _ApxSafeAreaIgnorer>.make(m, c, old, cx, new: { _ApxSafeAreaIgnorer($0, $1) }, tune: { w, _ in w.edges = e; w.regions = g; w.sizeChanged() })
  }
}
@frozen public struct _SafeAreaRegionsIgnoringLayout: ViewModifier {             // LAYOUT: probed
  public typealias Body = Never
  public var regions: SafeAreaRegions
  public var edges: Edge.Set
  @inlinable public init(regions: SafeAreaRegions, edges: Edge.Set) { self.regions = regions; self.edges = edges }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxSafeAreaIgnorer.make(m, m.edges, m.regions, c, old, cx) }
}
@frozen public struct _SafeAreaIgnoringLayout: ViewModifier {                    // LAYOUT: probed
  public typealias Body = Never
  public var edges: Edge.Set
  @inlinable public init(edges: Edge.Set = .all) { self.edges = edges }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxSafeAreaIgnorer.make(m, m.edges, .all, c, old, cx) }
}

/// Makes the safe area of its content smaller, by a view at an edge or by an amount. The content is laid out in what is left; what ignores the safe
/// area in it, or a scroll view, goes on under the view.
final class _ApxInsetWrapper: _ApxWrapper, _ApxSafeAreaSource {
  var edge = Edge.bottom, alignment = Alignment.center, spacing: CGFloat = 0, fixed: EdgeInsets?
  private var bar: _ApxNode? { children.first }
  private func barSize(_ p: ProposedViewSize) -> CGSize {
    guard let bar else { return .zero }
    let across = edge == .top || edge == .bottom
    return bar.size(across ? ProposedViewSize(width: p.width, height: nil) : ProposedViewSize(width: nil, height: p.height))
  }
  private func insets(_ p: ProposedViewSize) -> EdgeInsets {
    if let fixed { return fixed }
    let z = barSize(p)
    var i = EdgeInsets()
    switch edge {
    case .top: i.top = z.height + spacing
    case .bottom: i.bottom = z.height + spacing
    case .leading: i.leading = z.width + spacing
    case .trailing: i.trailing = z.width + spacing
    }
    return i
  }
  private func less(_ p: ProposedViewSize, _ i: EdgeInsets) -> ProposedViewSize {
    ProposedViewSize(width: p.width.map { max(0, $0 - i.leading - i.trailing) }, height: p.height.map { max(0, $0 - i.top - i.bottom) })
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let i = insets(p), z = inside.size(less(p, i))
    return CGSize(width: z.width + i.leading + i.trailing, height: z.height + i.top + i.bottom)
  }
  private var safe: CGRect?, own: CGRect?                      // where the content is, and where all is
  override func arrange(_ r: CGRect) {
    let i = insets(asked), mirrored = context.environment.layoutDirection == .rightToLeft
    let new = CGRect(x: r.minX + (mirrored ? i.trailing : i.leading), y: r.minY + i.top, width: max(0, r.width - i.leading - i.trailing), height: max(0, r.height - i.top - i.bottom))
    if safe != new || own != r { safe = new; own = r; inside.forgetPlaces() }
    inside.place(new, less(asked, i))
    guard let bar else { return }
    let z = barSize(asked), own = ViewDimensions(node: nil, size: r.size), d = ViewDimensions(node: bar, size: z)
    var x = own[alignment.horizontal] - d[alignment.horizontal], y = own[alignment.vertical] - d[alignment.vertical]
    switch edge {
    case .top: y = 0
    case .bottom: y = r.height - z.height
    case .leading: x = 0
    case .trailing: x = r.width - z.width
    }
    if mirrored { x = r.width - x - z.width }
    bar.place(CGRect(x: r.minX + x, y: r.minY + y, width: z.width, height: z.height), ProposedViewSize(z))
  }
  override var drawn: [_ApxNode] { [inside] + children }
  /// Beyond the content is the bar, and beyond that what this node could reach itself.
  func safeArea(for below: _ApxNode) -> (safe: CGRect, all: CGRect)? {
    guard below === inside, let safe, let own else { return nil }
    return (inLayout(safe), inLayout(reachingOut(own, .all)))
  }
  /// How far a scroll view that ends at the content's edges goes on, all in the coordinates that this node is placed in.
  var room: (content: CGRect, all: CGRect)? { if let safe, let own { (safe, own) } else { nil } }
  func show<V: View>(_ v: V) {
    let was = children.first, n = _ApxLayoutNode.make(ZStackLayout(alignment: alignment), v, was, context)
    if n !== was { children = [n]; n.viewsChanged() }
    sizeChanged()
  }
}
@frozen public struct _InsetViewModifier<Inset: View>: ViewModifier {           // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var content: Inset
  @usableFromInline var regions: SafeAreaRegions
  @usableFromInline var spacing: CGFloat?
  @usableFromInline var edge: Edge
  @usableFromInline var alignment: _ApxAlignmentKey
  init(_ c: Inset, _ e: Edge, _ a: _ApxAlignmentKey, _ s: CGFloat?) { content = c; regions = .container; edge = e; alignment = a; spacing = s }
  /// UNDOCUMENTED: the spacing when none is given: none.
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxInsetWrapper>.make(m, c, old, cx, new: { _ApxInsetWrapper($0, $1) }, tune: { w, m in
      w.edge = m.edge; w.alignment = m.alignment.isVertical ? Alignment(horizontal: .center, vertical: VerticalAlignment(m.alignment.id)) : Alignment(horizontal: HorizontalAlignment(m.alignment.id), vertical: .center); w.spacing = m.spacing ?? 0; w.show(m.content)
    })
  }
}
public struct SafeAreaPaddingModifier: ViewModifier {
  public typealias Body = Never
  var edges: Edge.Set, insets: EdgeInsets?
  nonisolated public init(edges: Edge.Set, insets: EdgeInsets?) { self.edges = edges; self.insets = insets }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxInsetWrapper>.make(m, c, old, cx, new: { _ApxInsetWrapper($0, $1) }, tune: { w, m in
      let i = m.insets ?? EdgeInsets(_all: 16)
      func on(_ e: Edge.Set, _ v: CGFloat) -> CGFloat { m.edges.contains(e) ? v : 0 }
      w.fixed = EdgeInsets(top: on(.top, i.top), leading: on(.leading, i.leading), bottom: on(.bottom, i.bottom), trailing: on(.trailing, i.trailing)); w.sizeChanged()
    })
  }
}
extension View {
  public func safeAreaInset<T>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> T) -> some View where T: View {
    modifier(_InsetViewModifier(content(), edge == .top ? .top : .bottom, alignment.key, spacing))
  }
  public func safeAreaInset<T>(edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> T) -> some View where T: View {
    modifier(_InsetViewModifier(content(), edge == .leading ? .leading : .trailing, alignment.key, spacing))
  }
  /// As an inset; the blur at the edge of what scrolls under it is not drawn.
  public func safeAreaBar<T>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> T) -> some View where T: View {
    modifier(_InsetViewModifier(content(), edge == .top ? .top : .bottom, alignment.key, spacing))
  }
  public func safeAreaBar<T>(edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> T) -> some View where T: View {
    modifier(_InsetViewModifier(content(), edge == .leading ? .leading : .trailing, alignment.key, spacing))
  }
  public func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View { modifier(_SafeAreaRegionsIgnoringLayout(regions: regions, edges: edges)) }
  nonisolated public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> some View { modifier(_SafeAreaIgnoringLayout(edges: edges)) }
  nonisolated public func safeAreaPadding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View { modifier(SafeAreaPaddingModifier(edges: edges, insets: length.map(EdgeInsets.init(_all:)))) }
  nonisolated public func safeAreaPadding(_ insets: EdgeInsets) -> some View { modifier(SafeAreaPaddingModifier(edges: .all, insets: insets)) }
  nonisolated public func safeAreaPadding(_ length: CGFloat) -> some View { safeAreaPadding(.all, length) }
}

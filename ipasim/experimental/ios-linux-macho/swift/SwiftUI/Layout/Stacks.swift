// VStack, HStack, ZStack, Spacer. The stack of an app holds a `_VariadicView.Tree`, whose root is one of the `_...Layout`s; the
// public `VStackLayout` and its like do the work.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One line of views. Room is given by priority, and among equals to the least flexible first, each an equal share of the rest. Spacers get what is left.
private struct Line {
  let vertical: Bool, spacing: CGFloat?, subviews: LayoutSubviews
  func main(_ s: CGSize) -> CGFloat { vertical ? s.height : s.width }
  func ask(_ m: CGFloat?, _ p: ProposedViewSize) -> ProposedViewSize { vertical ? ProposedViewSize(width: p.width, height: m) : ProposedViewSize(width: m, height: p.height) }
  /// Between each and the one before it. UNDOCUMENTED: none beside a Spacer.
  var gaps: [CGFloat] {
    subviews.indices.map { i in
      if i == subviews.startIndex { return 0 }
      if let spacing { return spacing }
      if subviews[i].node.isSpacer || subviews[i - 1].node.isSpacer { return 0 }
      return subviews[i - 1].spacing.distance(to: subviews[i].spacing, along: vertical ? .vertical : .horizontal)
    }
  }
  /// What each is asked with in the end.
  func proposals(_ p: ProposedViewSize, _ gaps: [CGFloat]) -> [ProposedViewSize] {
    let n = subviews.count
    guard let all = vertical ? p.height : p.width, all.isFinite else { return Array(repeating: ask(vertical ? p.height : p.width, p), count: n) }
    if n == 1 { return [ask(all, p)] }
    var out = Array(repeating: p, count: n), rest = all - gaps.reduce(0, +)
    let s = Array(subviews), least = s.map { main($0.sizeThatFits(ask(0, p))) }
    let flexible = zip(s, least).map { main($0.sizeThatFits(ask(.infinity, p))) - $1 }, priority = s.map { $0.node.isSpacer ? -.infinity : $0.priority }
    var held = least.reduce(0, +)                              // what those of a lower priority need at least
    for level in Set(priority).sorted(by: >) {
      let group = (0 ..< n).filter { priority[$0] == level }.sorted { (flexible[$0], $0) < (flexible[$1], $1) }
      for i in group { held -= least[i] }
      for (k, i) in group.enumerated() {
        out[i] = ask(max(0, (rest - held) / CGFloat(group.count - k)), p)
        rest -= main(s[i].sizeThatFits(out[i]))
      }
    }
    return out
  }
  /// The size of the line, and where each goes in it. `guide` is the place of the common guide in a view.
  func arrange(_ p: ProposedViewSize, _ guide: (ViewDimensions) -> CGFloat) -> (size: CGSize, places: [(at: CGPoint, proposal: ProposedViewSize)]) {
    let gaps = gaps, ask = proposals(p, gaps), d = zip(subviews, ask).map { $0.dimensions(in: $1) }
    var before: CGFloat = 0, after: CGFloat = 0, at: CGFloat = 0, places: [(at: CGPoint, proposal: ProposedViewSize)] = []
    let guides = d.map(guide)
    for (d, g) in zip(d, guides) { before = max(before, g); after = max(after, (vertical ? d.width : d.height) - g) }
    for i in d.indices {
      at += gaps[i]
      places.append((vertical ? CGPoint(x: before - guides[i], y: at) : CGPoint(x: at, y: before - guides[i]), ask[i]))
      at += main(d[i].size)
    }
    let across = d.isEmpty ? 0 : before + after
    return (vertical ? CGSize(width: across, height: at) : CGSize(width: at, height: across), places)
  }
  func place(in b: CGRect, _ p: ProposedViewSize, _ guide: (ViewDimensions) -> CGFloat) {
    for (s, a) in zip(subviews, arrange(p, guide).places) { s.place(at: CGPoint(x: b.origin.x + a.at.x, y: b.origin.y + a.at.y), proposal: a.proposal) }
  }
}

@frozen public struct VStackLayout: Layout, _ApxMergesGuides {
  public var alignment: HorizontalAlignment
  public var spacing: CGFloat?
  @inlinable public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
  public static var layoutProperties: LayoutProperties { var p = LayoutProperties(); p.stackOrientation = .vertical; return p }
  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { Line(vertical: true, spacing: spacing, subviews: subviews).arrange(proposal) { $0[alignment] }.size }
  public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { Line(vertical: true, spacing: spacing, subviews: subviews).place(in: bounds, proposal) { $0[alignment] } }
}
@frozen public struct HStackLayout: Layout, _ApxMergesGuides {
  public var alignment: VerticalAlignment
  public var spacing: CGFloat?
  @inlinable public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
  public static var layoutProperties: LayoutProperties { var p = LayoutProperties(); p.stackOrientation = .horizontal; return p }
  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { Line(vertical: false, spacing: spacing, subviews: subviews).arrange(proposal) { $0[alignment] }.size }
  public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { Line(vertical: false, spacing: spacing, subviews: subviews).place(in: bounds, proposal) { $0[alignment] } }
}
@frozen public struct ZStackLayout: Layout, _ApxMergesGuides {
  public var alignment: Alignment
  @inlinable public init(alignment: Alignment = .center) { self.alignment = alignment }
  private func extent(_ p: ProposedViewSize, _ s: Subviews) -> (left: CGFloat, right: CGFloat, up: CGFloat, down: CGFloat, all: [ViewDimensions]) {
    let all = s.map { $0.dimensions(in: p) }
    var l: CGFloat = 0, r: CGFloat = 0, u: CGFloat = 0, d: CGFloat = 0
    for v in all { let x = v[alignment.horizontal], y = v[alignment.vertical]; l = max(l, x); r = max(r, v.width - x); u = max(u, y); d = max(d, v.height - y) }
    return (l, r, u, d, all)
  }
  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let e = extent(proposal, subviews); return CGSize(width: e.left + e.right, height: e.up + e.down) }
  public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let e = extent(proposal, subviews)
    for (s, d) in zip(subviews, e.all) { s.place(at: CGPoint(x: bounds.origin.x + e.left - d[alignment.horizontal], y: bounds.origin.y + e.up - d[alignment.vertical]), proposal: proposal) }
  }
}

@frozen public struct _VStackLayout: _VariadicView_UnaryViewRoot, Animatable {    // LAYOUT: probed
  public typealias Body = Never
  public var alignment: HorizontalAlignment
  public var spacing: CGFloat?
  @inlinable public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
  nonisolated public static func _apxRoot<C: View>(_ r: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(VStackLayout(alignment: r.alignment, spacing: r.spacing), c, old, cx) }
}
@frozen public struct _HStackLayout: _VariadicView_UnaryViewRoot, Animatable {    // LAYOUT: probed
  public typealias Body = Never
  public var alignment: VerticalAlignment
  public var spacing: CGFloat?
  @inlinable public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing }
  nonisolated public static func _apxRoot<C: View>(_ r: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(HStackLayout(alignment: r.alignment, spacing: r.spacing), c, old, cx) }
}
@frozen public struct _ZStackLayout: _VariadicView_UnaryViewRoot, Animatable {    // LAYOUT: probed
  public typealias Body = Never
  public var alignment: Alignment
  @inlinable public init(alignment: Alignment = .center) { self.alignment = alignment }
  nonisolated public static func _apxRoot<C: View>(_ r: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(ZStackLayout(alignment: r.alignment), c, old, cx) }
}
@frozen public struct VStack<Content: View>: View {
  public typealias Body = Never
  @usableFromInline var _tree: _VariadicView.Tree<_VStackLayout, Content>
  @inlinable nonisolated public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    _tree = .init(root: _VStackLayout(alignment: alignment, spacing: spacing), content: content())
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _VStackLayout._apxRoot(v._tree.root, v._tree.content, old, cx) }
}
@frozen public struct HStack<Content: View>: View {
  public typealias Body = Never
  @usableFromInline var _tree: _VariadicView.Tree<_HStackLayout, Content>
  @inlinable nonisolated public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    _tree = .init(root: _HStackLayout(alignment: alignment, spacing: spacing), content: content())
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _HStackLayout._apxRoot(v._tree.root, v._tree.content, old, cx) }
}
@frozen public struct ZStack<Content: View>: View {
  public typealias Body = Never
  @usableFromInline var _tree: _VariadicView.Tree<_ZStackLayout, Content>
  @inlinable nonisolated public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
    _tree = .init(root: _ZStackLayout(alignment: alignment), content: content())
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ZStackLayout._apxRoot(v._tree.root, v._tree.content, old, cx) }
}

/// Takes the room that is left along the stack it stands in; outside of one in both directions.
@frozen public struct Spacer: View {
  public typealias Body = Never
  public var minLength: CGFloat?
  @inlinable nonisolated public init(minLength: CGFloat? = nil) { self.minLength = minLength }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSpacerNode ?? _ApxSpacerNode(cx)
    n.context = cx
    if n !== old || n.length != v.minLength { n.length = v.minLength; n.sizeChanged() }
    return n
  }
}
final class _ApxSpacerNode: _ApxNode {
  override var isSpacer: Bool { true }
  var length: CGFloat?
  override var elements: [_ApxNode] { [self] }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let least = length ?? 8                                    // UNDOCUMENTED: the default is "the system's spacing"
    func along(_ v: CGFloat?) -> CGFloat { max(least, v ?? least) }
    switch stackAxis {
    case .horizontal: return CGSize(width: along(p.width), height: 0)
    case .vertical: return CGSize(width: 0, height: along(p.height))
    case nil: return CGSize(width: along(p.width), height: along(p.height))
    }
  }
}

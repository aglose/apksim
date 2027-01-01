// The public `Layout`, which every container here is one of, and the nodes around it.
import Foundation

/// One as the key of a dictionary, which Apple's cannot be.
struct _ApxAsked: Hashable { let width: CGFloat?, height: CGFloat?; init(_ p: ProposedViewSize) { width = p.width; height = p.height } }
@frozen public struct ProposedViewSize: Equatable {
  public var width: CGFloat?
  public var height: CGFloat?
  public static let zero = ProposedViewSize(width: 0, height: 0)
  public static let unspecified = ProposedViewSize(width: nil, height: nil)
  public static let infinity = ProposedViewSize(width: .infinity, height: .infinity)
  @inlinable public init(width: CGFloat?, height: CGFloat?) { self.width = width; self.height = height }
  @inlinable public init(_ size: CGSize) { self.init(width: size.width, height: size.height) }
  @inlinable public func replacingUnspecifiedDimensions(by size: CGSize = CGSize(width: 10, height: 10)) -> CGSize {
    CGSize(width: width ?? size.width, height: height ?? size.height)
  }
}

/// How much room a view wants around it. UNDOCUMENTED: 8 points to every neighbour until measured.
public struct ViewSpacing: Sendable {
  var top: CGFloat = 8, leading: CGFloat = 8, bottom: CGFloat = 8, trailing: CGFloat = 8
  public init() {}
  init(all: CGFloat) { top = all; leading = all; bottom = all; trailing = all }
  public mutating func formUnion(_ other: ViewSpacing, edges: Edge.Set = .all) {
    if edges.contains(.top) { top = max(top, other.top) }
    if edges.contains(.leading) { leading = max(leading, other.leading) }
    if edges.contains(.bottom) { bottom = max(bottom, other.bottom) }
    if edges.contains(.trailing) { trailing = max(trailing, other.trailing) }
  }
  public func union(_ other: ViewSpacing, edges: Edge.Set = .all) -> ViewSpacing { var s = self; s.formUnion(other, edges: edges); return s }
  public func distance(to next: ViewSpacing, along axis: Axis) -> CGFloat {
    axis == .horizontal ? max(trailing, next.leading) : max(bottom, next.top)
  }
}

public struct LayoutProperties: Sendable {
  public var stackOrientation: Axis?
  public init() { stackOrientation = nil }
}
/// A value that a view has for the layout it stands in: `layoutValue(key:value:)`.
public protocol LayoutValueKey { associatedtype Value; static var defaultValue: Value { get } }
enum _ApxLayoutValue<K: LayoutValueKey>: _ViewTraitKey { static var defaultValue: K.Value { K.defaultValue } }
extension View {
  nonisolated public func layoutValue<K: LayoutValueKey>(key: K.Type, value: K.Value) -> some View { _trait(_ApxLayoutValue<K>.self, value) }
  nonisolated public func layoutPriority(_ value: Double) -> some View { _trait(LayoutPriorityTraitKey.self, value) }
}
public struct LayoutPriorityTraitKey: _ViewTraitKey { public static var defaultValue: Double { 0 } }

/// Right to left: a layout works from left to right, and what it places is mirrored in its bounds, whose two sides add up to this. Kept beside the
/// subviews and not in them: a layout may keep those that `makeCache` was given, before there were bounds.
nonisolated(unsafe) private var mirror: CGFloat?
private func mirroring<R>(_ d: LayoutDirection, in b: CGRect?, _ f: () -> R) -> R {
  let was = mirror; defer { mirror = was }
  mirror = d == .rightToLeft ? b.map { $0.minX + $0.maxX } : nil
  return f()
}
public struct LayoutSubview: Equatable {
  let node: _ApxNode
  public static func == (a: LayoutSubview, b: LayoutSubview) -> Bool { a.node === b.node }
  public func _trait<K: _ViewTraitKey>(key: K.Type) -> K.Value { node.trait(K.self) ?? K.defaultValue }
  public subscript<K: LayoutValueKey>(key: K.Type) -> K.Value { node.trait(_ApxLayoutValue<K>.self) ?? K.defaultValue }
  public var priority: Double { node.trait(LayoutPriorityTraitKey.self) ?? 0 }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { node.size(proposal) }
  public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions { ViewDimensions(node: node, size: node.size(proposal)) }
  public var spacing: ViewSpacing { ViewSpacing() }
  public func place(at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {
    let z = node.size(proposal)
    var x = position.x - anchor.x * z.width
    if let mirror { x = mirror - x - z.width }
    node.place(CGRect(x: x, y: position.y - anchor.y * z.height, width: z.width, height: z.height), proposal)
  }
}
public struct LayoutSubviews: Equatable, RandomAccessCollection {
  public typealias SubSequence = LayoutSubviews
  public typealias Element = LayoutSubview
  public typealias Index = Int
  public typealias Indices = Range<Int>
  let nodes: ArraySlice<_ApxNode>
  public var layoutDirection: LayoutDirection
  init(_ n: ArraySlice<_ApxNode>, _ d: LayoutDirection) { nodes = n; layoutDirection = d }
  public static func == (a: LayoutSubviews, b: LayoutSubviews) -> Bool { a.layoutDirection == b.layoutDirection && a.elementsEqual(b) }
  public var startIndex: Int { nodes.startIndex }
  public var endIndex: Int { nodes.endIndex }
  public subscript(index: Int) -> LayoutSubview { LayoutSubview(node: nodes[index]) }
  public subscript(bounds: Range<Int>) -> LayoutSubviews { LayoutSubviews(nodes[bounds], layoutDirection) }
  public subscript<S: Sequence>(indices: S) -> LayoutSubviews where S.Element == Int { LayoutSubviews(ArraySlice(indices.map { nodes[$0] }), layoutDirection) }
}

@preconcurrency public protocol Layout: Sendable, Animatable {
  static var layoutProperties: LayoutProperties { get }
  associatedtype Cache = Void
  typealias Subviews = LayoutSubviews
  func makeCache(subviews: Subviews) -> Cache
  func updateCache(_ cache: inout Cache, subviews: Subviews)
  func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache)
  func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat?
  func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat?
  static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs, body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs
}
extension Layout {
  public static var layoutProperties: LayoutProperties { LayoutProperties() }
  public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }
  public func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing { ViewSpacing() }
  public func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
  public func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
  public static func _makeLayoutView(root: _GraphValue<Self>, inputs: _ViewInputs, body: (_Graph, _ViewInputs) -> _ViewListOutputs) -> _ViewOutputs { _apxNotRun("_makeLayoutView") }
  public func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View { _ApxLayoutView(layout: self, content: content()) }
}
extension Layout where Cache == Void {
  public func makeCache(subviews: Subviews) {}
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews) -> CGSize { var c: Void = (); return sizeThatFits(proposal: p, subviews: s, cache: &c) }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews) { var c: Void = (); placeSubviews(in: b, proposal: p, subviews: s, cache: &c) }
}
struct _ApxLayoutView<L: Layout, C: View>: View {
  var layout: L, content: C
  typealias Body = Never
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(v.layout, v.content, old, cx) }
}

/// A layout whose guides are those of what is in it, where that has any: `Text("a").alignmentGuide(.mine) {}` in a VStack in an HStack(alignment: .mine).
/// UNDOCUMENTED: of several the mean; the first baseline of all, and the last. An app's own layout has no guide but those it gives.
protocol _ApxMergesGuides { var mergesGuides: Bool { get } }
/// Its cache is of the views, and is made anew after each change: until then it keeps none that went.
protocol _ApxCachesViews {}
/// Its points are those of a coordinate space, which is as on the screen, and not mirrored.
protocol _ApxAsSeen {}
extension _ApxMergesGuides { var mergesGuides: Bool { true } }

/// Every container, ours and the app's: one node around the public protocol.
protocol _ApxOriented: _ApxNode { var orientation: Axis? { get } }
public final class _ApxLayoutNode<L: Layout>: _ApxNode, _ApxOriented {
  var orientation: Axis? { (goal as? AnyLayout)?.orientation ?? L.layoutProperties.stackOrientation }
  /// `goal` on its way there.
  var layout: L
  private var goal: L
  private var cache: L.Cache?, seen: [_ApxNode]?, cacheIsOld = false
  private let cachesViews: Bool, isAsSeen: Bool
  init(_ l: L, _ cx: _ApxContext) { layout = l; goal = l; cachesViews = l is any _ApxCachesViews; isAsSeen = l is any _ApxAsSeen; super.init(cx) }
  private func show(_ l: L) { layout = l; cache = nil; sizeChanged() }
  public override var elements: [_ApxNode] { [self] }
  /// Traits are for the container that a view stands in, not for the one around that.
  public override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  public override var drawn: [_ApxNode] {                      // a higher zIndex in front, else as they come
    let e = elementsInside
    if !e.contains(where: { $0.trait(ZIndexTraitKey.self) != nil }) { return e }
    return e.enumerated().sorted { ($0.element.trait(ZIndexTraitKey.self) ?? 0, $0.offset) < ($1.element.trait(ZIndexTraitKey.self) ?? 0, $1.offset) }.map(\.element)
  }
  private var elementsInside: [_ApxNode] { if let seen { return seen }; let e = children.flatMap(\.elements); seen = e; return e }
  override func dropped() { seen = nil; cacheIsOld = true; if cachesViews { cache = nil }; if !guides.isEmpty { guides = [:] } }
  private struct GuideKey: Hashable { let guide: ObjectIdentifier, isVertical: Bool, width: CGFloat, height: CGFloat }
  private var guides: [GuideKey: CGFloat?] = [:]               // a stack of a thousand rows asks each of them several times
  private func with<R>(in b: CGRect? = nil, _ f: (LayoutSubviews, inout L.Cache) -> R) -> R {
    let s = LayoutSubviews(elementsInside[...], context.environment.layoutDirection)
    // Not lent from here: a scroll view that is placed corrects its offset, which can change its size and so tell this node (`dropped`).
    var c = cache ?? layout.makeCache(subviews: s)
    if cache != nil && cacheIsOld { cache = nil; layout.updateCache(&c, subviews: s) }
    cache = nil; cacheIsOld = false
    defer { if !cachesViews || !cacheIsOld { cache = c } }
    return mirroring(isAsSeen ? .leftToRight : s.layoutDirection, in: b) { f(s, &c) }
  }
  public override func measure(_ p: ProposedViewSize) -> CGSize { with { layout.sizeThatFits(proposal: p, subviews: $0, cache: &$1) } }
  public override func arrange(_ r: CGRect) {
    with(in: r) { layout.placeSubviews(in: r, proposal: asked, subviews: $0, cache: &$1) }
  }
  public override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    let key: GuideKey
    switch k {
    case .horizontal(let id): key = GuideKey(guide: ObjectIdentifier(id), isVertical: false, width: d.width, height: d.height)
    case .vertical(let id): key = GuideKey(guide: ObjectIdentifier(id), isVertical: true, width: d.width, height: d.height)
    }
    if let known = guides[key] { return known }
    let g = findGuide(k, d)
    guides[key] = .some(g); return g
  }
  private func findGuide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    let r = CGRect(origin: .zero, size: d.size), p = ProposedViewSize(d.size)
    let own: CGFloat? = with { s, c in
      switch k {
      case .horizontal(let id): return layout.explicitAlignment(of: HorizontalAlignment(id), in: r, proposal: p, subviews: s, cache: &c)
      case .vertical(let id): return layout.explicitAlignment(of: VerticalAlignment(id), in: r, proposal: p, subviews: s, cache: &c)
      }
    }
    if own != nil || (layout as? any _ApxMergesGuides)?.mergesGuides != true { return own }
    if !elementsInside.contains(where: { $0.guide(k, ViewDimensions(node: $0, size: d.size)) != nil }) { return nil }
    let probes = elementsInside.map { _ApxProbe($0, context) }, s = LayoutSubviews((probes as [_ApxNode])[...], context.environment.layoutDirection)
    var c = layout.makeCache(subviews: s), all: [CGFloat] = []
    mirroring(isAsSeen ? .leftToRight : s.layoutDirection, in: r) { layout.placeSubviews(in: r, proposal: p, subviews: s, cache: &c) }
    for n in probes {
      guard let at = n.frame, let g = n.real.guide(k, ViewDimensions(node: n.real, size: at.size)) else { continue }
      if case .horizontal = k { all.append(at.origin.x + g) } else { all.append(at.origin.y + g) }
    }
    if all.isEmpty { return nil }
    if case .vertical(let id) = k {
      if id == VerticalAlignment.FirstBaseline.self { return all.min() }
      if id == VerticalAlignment.LastBaseline.self { return all.max() }
    }
    return all.reduce(0, +) / CGFloat(all.count)
  }
  static func make<C: View>(_ l: L, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxLayoutNode<L> ?? _ApxLayoutNode(l, cx)
    let turned = n.context.environment.layoutDirection != cx.environment.layoutDirection
    n.context = cx
    if turned || !_apxSame(n.goal, l) {
      let was = n.goal
      n.goal = l
      if !_apxAnimate(n, _ApxRunKey.layout, from: was, to: l, { [unowned n] l in n.show(l) }) { n.show(l) }
    }
    n.only(c, cx.inside); return n
  }
}

/// A layout around one element: padding, frame, offset, aspect ratio, fixed size.
public final class _ApxLayoutWrapper<L: Layout>: _ApxWrapper {
  var layout: L { didSet { cache = nil } }
  private var cache: L.Cache?
  private let isAsSeen: Bool
  init(_ l: L, _ e: _ApxNode, _ cx: _ApxContext) { layout = l; isAsSeen = l is any _ApxAsSeen; super.init(e, cx) }
  private func with<R>(in b: CGRect? = nil, _ f: (LayoutSubviews, inout L.Cache) -> R) -> R {
    let s = LayoutSubviews([inside][...], context.environment.layoutDirection)
    var c = cache ?? layout.makeCache(subviews: s)       // not lent from here, see `_ApxLayoutNode`
    cache = nil
    let was = drops
    defer { if drops == was { cache = c } }
    return mirroring(isAsSeen ? .leftToRight : s.layoutDirection, in: b) { f(s, &c) }
  }
  private var drops = 0
  override func dropped() { cache = nil; drops += 1 }
  public override func measure(_ p: ProposedViewSize) -> CGSize { with { layout.sizeThatFits(proposal: p, subviews: $0, cache: &$1) } }
  public override func arrange(_ r: CGRect) { with(in: r) { layout.placeSubviews(in: r, proposal: asked, subviews: $0, cache: &$1) } }
  /// The content's guide, moved by where the layout puts it, unless the layout has one of its own.
  public override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    let r = CGRect(origin: .zero, size: d.size), p = ProposedViewSize(d.size)
    let own: CGFloat? = with { s, c in
      switch k {
      case .horizontal(let id): return layout.explicitAlignment(of: HorizontalAlignment(id), in: r, proposal: p, subviews: s, cache: &c)
      case .vertical(let id): return layout.explicitAlignment(of: VerticalAlignment(id), in: r, proposal: p, subviews: s, cache: &c)
      }
    }
    if own != nil { return own }
    let probe = _ApxProbe(inside, context)
    with { s, c in layout.placeSubviews(in: r, proposal: p, subviews: LayoutSubviews([probe][...], s.layoutDirection), cache: &c) }
    guard let at = probe.frame, let g = inside.guide(k, ViewDimensions(node: inside, size: at.size)) else { return nil }
    if case .horizontal = k { return at.origin.x + g } else { return at.origin.y + g }
  }
  static func make<C: View>(_ l: L, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<L, _ApxLayoutWrapper<L>>.make(l, c, old, cx, new: { _ApxLayoutWrapper(l, $0, $1) },
                                                 tune: { w, l in if !_apxSame(w.layout, l) { w.layout = l; w.sizeChanged() } })      // in another environment it is the same frame
  }
}
/// Stands for an element to find out where a layout would put it, without moving it.
private final class _ApxProbe: _ApxNode {
  let real: _ApxNode
  init(_ n: _ApxNode, _ cx: _ApxContext) { real = n; super.init(cx) }
  override var elements: [_ApxNode] { [self] }
  override func measure(_ p: ProposedViewSize) -> CGSize { real.size(p) }
  override func arrange(_ r: CGRect) {}
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { real.trait(k) }
  override var isSpacer: Bool { real.isSpacer }
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { real.guide(k, d) }
}

// MARK: AnyLayout

/// A layout whose kind can change while the views in it stay the same ones.
@frozen public struct AnyLayout: Layout {                                       // LAYOUT: probed
  public struct Cache { var of: Any }
  @usableFromInline class Storage {
    var orientation: Axis? { nil }
    var merges: Bool { false }
    func isSame(_ o: Storage) -> Bool { false }
    func makeCache(_ s: LayoutSubviews) -> Any { fatalError() }
    func updateCache(_ c: inout Any, _ s: LayoutSubviews) {}
    func spacing(_ s: LayoutSubviews, _ c: inout Any) -> ViewSpacing { ViewSpacing() }
    func size(_ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGSize { .zero }
    func place(_ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) {}
    func guide(_ g: HorizontalAlignment, _ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGFloat? { nil }
    func guide(_ g: VerticalAlignment, _ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGFloat? { nil }
  }
  final class Of<L: Layout>: Storage {
    let layout: L
    init(_ l: L) { layout = l }
    override var orientation: Axis? { L.layoutProperties.stackOrientation }
    override var merges: Bool { (layout as? any _ApxMergesGuides)?.mergesGuides ?? false }
    override func isSame(_ o: Storage) -> Bool { (o as? Of<L>).map { _apxSame($0.layout, layout) } ?? false }
    private func with<R>(_ c: inout Any, _ s: LayoutSubviews, _ f: (inout L.Cache) -> R) -> R {
      var mine = c as? L.Cache ?? layout.makeCache(subviews: s)
      defer { c = mine }
      return f(&mine)
    }
    override func makeCache(_ s: LayoutSubviews) -> Any { layout.makeCache(subviews: s) }
    override func updateCache(_ c: inout Any, _ s: LayoutSubviews) { with(&c, s) { layout.updateCache(&$0, subviews: s) } }
    override func spacing(_ s: LayoutSubviews, _ c: inout Any) -> ViewSpacing { with(&c, s) { layout.spacing(subviews: s, cache: &$0) } }
    override func size(_ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGSize { with(&c, s) { layout.sizeThatFits(proposal: p, subviews: s, cache: &$0) } }
    override func place(_ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) { with(&c, s) { layout.placeSubviews(in: b, proposal: p, subviews: s, cache: &$0) } }
    override func guide(_ g: HorizontalAlignment, _ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGFloat? { with(&c, s) { layout.explicitAlignment(of: g, in: b, proposal: p, subviews: s, cache: &$0) } }
    override func guide(_ g: VerticalAlignment, _ b: CGRect, _ p: ProposedViewSize, _ s: LayoutSubviews, _ c: inout Any) -> CGFloat? { with(&c, s) { layout.explicitAlignment(of: g, in: b, proposal: p, subviews: s, cache: &$0) } }
  }
  @usableFromInline var storage: Storage
  nonisolated public init<L: Layout>(_ layout: L) { storage = (layout as? AnyLayout)?.storage ?? Of(layout) }
  var orientation: Axis? { storage.orientation }
  public func makeCache(subviews: Subviews) -> Cache { Cache(of: storage.makeCache(subviews)) }
  public func updateCache(_ cache: inout Cache, subviews: Subviews) { storage.updateCache(&cache.of, subviews) }
  public func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing { storage.spacing(subviews, &cache.of) }
  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize { storage.size(proposal, subviews, &cache.of) }
  public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) { storage.place(bounds, proposal, subviews, &cache.of) }
  public func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { storage.guide(guide, bounds, proposal, subviews, &cache.of) }
  public func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { storage.guide(guide, bounds, proposal, subviews, &cache.of) }
}
extension AnyLayout: _ApxComparable { static func same(_ a: AnyLayout, _ b: AnyLayout) -> Bool { a.storage === b.storage || a.storage.isSame(b.storage) } }
extension AnyLayout: _ApxMergesGuides { var mergesGuides: Bool { storage.merges } }

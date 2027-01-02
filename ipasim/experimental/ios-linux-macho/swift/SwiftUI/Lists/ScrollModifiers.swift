// What modifiers ask of the scroll views in them, and what they are told of one.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@frozen public enum Visibility: Hashable, CaseIterable, Sendable { case automatic, visible, hidden }

public struct ScrollIndicatorVisibility: Equatable, Sendable {
  enum Kind { case automatic, visible, hidden, never }
  let kind: Kind
  public static var automatic: ScrollIndicatorVisibility { Self(kind: .automatic) }
  public static var visible: ScrollIndicatorVisibility { Self(kind: .visible) }
  public static var hidden: ScrollIndicatorVisibility { Self(kind: .hidden) }
  public static var never: ScrollIndicatorVisibility { Self(kind: .never) }
  var isHidden: Bool { kind == .hidden || kind == .never }
}
public struct ScrollBounceBehavior: Sendable {
  enum Kind { case automatic, always, basedOnSize }
  let kind: Kind
  public static var automatic: ScrollBounceBehavior { Self(kind: .automatic) }
  public static var always: ScrollBounceBehavior { Self(kind: .always) }
  public static var basedOnSize: ScrollBounceBehavior { Self(kind: .basedOnSize) }
  var isBySize: Bool { kind == .basedOnSize }
}
public struct ScrollDismissesKeyboardMode: Hashable, Sendable {
  enum Kind { case automatic, immediately, interactively, never }
  let kind: Kind
  public static var automatic: ScrollDismissesKeyboardMode { Self(kind: .automatic) }
  public static var immediately: ScrollDismissesKeyboardMode { Self(kind: .immediately) }
  public static var interactively: ScrollDismissesKeyboardMode { Self(kind: .interactively) }
  public static var never: ScrollDismissesKeyboardMode { Self(kind: .never) }
}
public struct ContentMarginPlacement: Sendable {
  enum Kind { case automatic, scrollContent, scrollIndicators }
  let kind: Kind
  public static var automatic: ContentMarginPlacement { Self(kind: .automatic) }
  public static var scrollContent: ContentMarginPlacement { Self(kind: .scrollContent) }
  public static var scrollIndicators: ContentMarginPlacement { Self(kind: .scrollIndicators) }
}
public struct ScrollEdgeEffectStyle: Hashable, Sendable {
  enum Kind { case automatic, hard, soft }
  let kind: Kind
  public static var automatic: ScrollEdgeEffectStyle { Self(kind: .automatic) }
  public static var hard: ScrollEdgeEffectStyle { Self(kind: .hard) }
  public static var soft: ScrollEdgeEffectStyle { Self(kind: .soft) }
}
public struct ScrollAnchorRole: Hashable, Sendable {
  enum Kind { case initialOffset, sizeChanges, alignment }
  let kind: Kind
  public static var initialOffset: ScrollAnchorRole { Self(kind: .initialOffset) }
  public static var sizeChanges: ScrollAnchorRole { Self(kind: .sizeChanges) }
  public static var alignment: ScrollAnchorRole { Self(kind: .alignment) }
}

struct _ApxMarginsModifier: ViewModifier {
  typealias Body = Never
  let edges: Edge.Set, insets: EdgeInsets?, content: Bool, indicators: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    // UNDOCUMENTED: `nil` is the usual margin, which on a phone is none; margins of two modifiers for the same edge: the inner one's.
    func set(_ e: inout EdgeInsets) {
      let i = m.insets ?? EdgeInsets()
      if m.edges.contains(.top) { e.top = i.top }
      if m.edges.contains(.bottom) { e.bottom = i.bottom }
      if m.edges.contains(.leading) { e.leading = i.leading }
      if m.edges.contains(.trailing) { e.trailing = i.trailing }
    }
    return _ApxEnvironmentNode.make(m, c, old, cx) { if m.content { set(&$0.scrollMargins.content) }; if m.indicators { set(&$0.scrollMargins.indicators) } }
  }
}
struct _ApxScrollSetting<V>: ViewModifier {
  typealias Body = Never
  let across: WritableKeyPath<EnvironmentValues, V>, down: WritableKeyPath<EnvironmentValues, V>, axes: Axis.Set, value: V
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { if m.axes.contains(.vertical) { $0[keyPath: m.down] = m.value }; if m.axes.contains(.horizontal) { $0[keyPath: m.across] = m.value } }
  }
}
/// A hook that a modifier makes once and tells its values again with each update.
struct _ApxHooked<H: _ApxScrollHook>: ViewModifier {
  typealias Body = Never
  let new: () -> H, tune: (H) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxScrollHookNode<H>.make(c, old, cx, new: m.new, tune: m.tune) }
}
extension View {
  func hooked<H: _ApxScrollHook>(_ n: @autoclosure @escaping () -> H, _ t: @escaping (H) -> Void) -> some View { modifier(_ApxHooked(new: n, tune: t)) }

  public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View {
    modifier(_ApxScrollSetting(across: \.horizontalScrollIndicatorVisibility, down: \.verticalScrollIndicatorVisibility, axes: axes, value: visibility))
  }
  public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View {
    modifier(_ApxScrollSetting(across: \.horizontalScrollBounceBehavior, down: \.verticalScrollBounceBehavior, axes: axes, value: behavior))
  }
  public func scrollDisabled(_ disabled: Bool) -> some View { environment(\.isScrollEnabled, !disabled) }
  public func scrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardMode) -> some View { environment(\.scrollDismissesKeyboardMode, mode) }
  public func scrollContentBackground(_ visibility: Visibility) -> some View { environment(\.scrollBackground, visibility) }
  nonisolated public func scrollClipDisabled(_ disabled: Bool = true) -> some View { environment(\.scrollIsUnclipped, disabled) }
  nonisolated public func contentMargins(_ edges: Edge.Set = .all, _ insets: EdgeInsets, for placement: ContentMarginPlacement = .automatic) -> some View {
    modifier(_ApxMarginsModifier(edges: edges, insets: insets, content: placement.kind != .scrollIndicators, indicators: placement.kind != .scrollContent))
  }
  nonisolated public func contentMargins(_ edges: Edge.Set = .all, _ length: CGFloat?, for placement: ContentMarginPlacement = .automatic) -> some View {
    modifier(_ApxMarginsModifier(edges: edges, insets: length.map { EdgeInsets(top: $0, leading: $0, bottom: $0, trailing: $0) }, content: placement.kind != .scrollIndicators, indicators: placement.kind != .scrollContent))
  }
  nonisolated public func contentMargins(_ length: CGFloat, for placement: ContentMarginPlacement = .automatic) -> some View { contentMargins(.all, length, for: placement) }
  nonisolated public func defaultScrollAnchor(_ anchor: UnitPoint?) -> some View { environment(\.scrollAnchors, _ApxScrollAnchors(start: anchor, growth: anchor, small: anchor)) }
  nonisolated public func defaultScrollAnchor(_ anchor: UnitPoint?, for role: ScrollAnchorRole) -> some View {
    transformEnvironment(\.scrollAnchors) { switch role.kind { case .initialOffset: $0.start = anchor; case .sizeChanges: $0.growth = anchor; case .alignment: $0.small = anchor } }
  }
  /// What a bar looks like that the content goes under: UIKit's bars ask the scroll view.
  nonisolated public func scrollEdgeEffectStyle(_ style: ScrollEdgeEffectStyle?, for edges: Edge.Set) -> some View {
    transformEnvironment(\.scrollEdges) { for e in Edge.allCases where edges.contains(Edge.Set(e)) { $0[e, default: _ApxScrollEdge()].style = style } }
  }
  nonisolated public func scrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
    transformEnvironment(\.scrollEdges) { for e in Edge.allCases where edges.contains(Edge.Set(e)) { $0[e, default: _ApxScrollEdge()].isHidden = hidden } }
  }
}

struct _ApxScrollEdge: Equatable { var style: ScrollEdgeEffectStyle?, isHidden = false }
extension EnvironmentValues {
  private enum Edges {}
  var scrollEdges: [Edge: _ApxScrollEdge] { get { self[_ApxKey(Edges.self, [:])] } set { self[_ApxKey(Edges.self, [:])] = newValue } }
}
#if canImport(UIKit)
extension UIScrollView {
  func apply(edges: [Edge: _ApxScrollEdge], _ d: LayoutDirection) {
    let rtl = d == .rightToLeft
    for (e, to) in [(Edge.top, topEdgeEffect), (.bottom, bottomEdgeEffect), (.leading, rtl ? rightEdgeEffect : leftEdgeEffect), (.trailing, rtl ? leftEdgeEffect : rightEdgeEffect)] {
      let s = edges[e] ?? _ApxScrollEdge()
      to.isHidden = s.isHidden
      to.style = switch s.style?.kind { case .hard?: .hard; case .soft?: .soft; default: .automatic }
    }
  }
}
#endif

// MARK: Told of the scroll view

final class _ApxGeometryHook<T: Equatable>: _ApxScrollHook {
  var of: ((ScrollGeometry) -> T)?, action: (T, T) -> Void = { _, _ in }
  private var last: T?
  override func moved(_ s: _ApxScrollNode) {
    guard let of else { return }
    let now = of(s.geometry), was = last
    last = now
    // UNDOCUMENTED: the first value is told of too, with itself as the old one.
    if was != now { action(was ?? now, now) }
  }
}
final class _ApxPhaseHook: _ApxScrollHook {
  var action: (ScrollPhase, ScrollPhase, ScrollPhaseChangeContext) -> Void = { _, _, _ in }
  override func phase(_ s: _ApxScrollNode, _ old: ScrollPhase, _ new: ScrollPhase) { action(old, new, ScrollPhaseChangeContext(geometry: s.geometry, velocity: s.velocity)) }
}
final class _ApxFlashHook: _ApxScrollHook {
  private var value: AnyHashable?, onAppear = false
  func set(_ v: AnyHashable?, _ a: Bool) { let other = value != nil && value != v; value = v; onAppear = a; if other { scroll?.ui.flash() } }
  override func entered(_ s: _ApxScrollNode) { super.entered(s); if onAppear { s.context.host.after(.appear) { [weak s] in s?.ui.flash() } } }
}
extension View {
  public func onScrollGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (ScrollGeometry) -> T, action: @escaping (_ oldValue: T, _ newValue: T) -> Void) -> some View {
    hooked(_ApxGeometryHook<T>()) { $0.of = transform; $0.action = action }
  }
  public func onScrollPhaseChange(_ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase) -> Void) -> some View { hooked(_ApxPhaseHook()) { $0.action = { o, n, _ in action(o, n) } } }
  public func onScrollPhaseChange(_ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase, _ context: ScrollPhaseChangeContext) -> Void) -> some View { hooked(_ApxPhaseHook()) { $0.action = action } }
  nonisolated public func scrollIndicatorsFlash(onAppear: Bool) -> some View { modifier(_ApxHooked(new: _ApxFlashHook.init, tune: { $0.set(nil, onAppear) })) }
  nonisolated public func scrollIndicatorsFlash(trigger value: some Equatable) -> some View { modifier(_ApxFlashTrigger(value: value)) }
}
private struct _ApxFlashTrigger<V: Equatable>: ViewModifier {
  let value: V
  @State private var count = 0
  func body(content: Content) -> some View { content.hooked(_ApxFlashHook()) { [count] in $0.set(count, false) }.onChange(of: value) { _ in count += 1 } }
}

// MARK: refreshable

public struct RefreshAction { let run: () async -> Void; public func callAsFunction() async { await run() } }
extension EnvironmentValues {
  private enum Refresh {}
  /// The one of `refreshable`, for the scroll views and the app's own views in it.
  public internal(set) var refresh: RefreshAction? { get { self[_ApxKey(Refresh.self, nil as _ApxRefresh?)]?.action } set { self[_ApxKey(Refresh.self, nil as _ApxRefresh?)] = newValue.map { a in let b = _ApxRefresh(); b.run = a.run; return b } } }
  var refreshBox: _ApxRefresh? { get { self[_ApxKey(Refresh.self, nil as _ApxRefresh?)] } set { self[_ApxKey(Refresh.self, nil as _ApxRefresh?)] = newValue } }
}
/// The same for as long as the modifier is there; what it runs is what the modifier has now.
final class _ApxRefresh { var run: () async -> Void = {}; var action: RefreshAction { RefreshAction { [self] in await run() } } }
private final class _ApxRefreshNode: _ApxNode { let box = _ApxRefresh(); var from: _ApxEnvironmentEntry?, inner: EnvironmentValues? }
struct _ApxRefreshModifier: ViewModifier {
  typealias Body = Never
  let action: @Sendable () async -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxRefreshNode ?? _ApxRefreshNode(cx)
    n.box.run = m.action; n.context = cx
    if n.inner == nil || n.from !== cx.environment.head { var e = cx.environment; e.refreshBox = n.box; n.from = cx.environment.head; n.inner = e }
    var down = cx
    down.environment = n.inner!
    n.only(c, down); return n
  }
}
extension View { nonisolated public func refreshable(action: @escaping @Sendable () async -> Void) -> some View { modifier(_ApxRefreshModifier(action: action)) } }

// MARK: Where a scroll comes to rest

public protocol ScrollTargetBehavior {
  func updateTarget(_ target: inout ScrollTarget, context: TargetContext)
  func properties(context: PropertiesContext) -> Properties
  static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs)
  func _updateEnvironment(_ environment: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext)
  typealias TargetContext = ScrollTargetBehaviorContext
  typealias PropertiesContext = ScrollTargetBehaviorPropertiesContext
  typealias Properties = ScrollTargetBehaviorProperties
}

extension ScrollTargetBehavior {
  public func properties(context: PropertiesContext) -> Properties { ScrollTargetBehaviorProperties() }
  public static func _makeInputs(_ behavior: _GraphValue<Self>, inputs: inout _ViewInputs) {}
  public func _updateEnvironment(_ environment: inout EnvironmentValues, context: _ScrollTargetBehaviorEnvironmentContext) {}
}
public struct ScrollTarget: Hashable { public var rect: CGRect; public var anchor: UnitPoint?; public init(rect: CGRect, anchor: UnitPoint? = nil) { self.rect = rect; self.anchor = anchor }
  public static func == (a: ScrollTarget, b: ScrollTarget) -> Bool { a.rect == b.rect && a.anchor == b.anchor }
  public func hash(into h: inout Hasher) { h.combine(rect.origin.x); h.combine(rect.origin.y); h.combine(rect.size.width); h.combine(rect.size.height) }
}
public struct ScrollTargetBehaviorContext {
  public let originalTarget: ScrollTarget, velocity: CGVector, contentSize: CGSize, containerSize: CGSize, axes: Axis.Set
  weak var scroll: _ApxScrollNode?
}
public struct ScrollTargetBehaviorProperties: Equatable { public init() {}; public var limitsScrolls = false }
public struct ScrollTargetBehaviorPropertiesContext {}
public struct _ScrollTargetBehaviorEnvironmentContext {}
public struct PagingScrollTargetBehavior: ScrollTargetBehavior {
  public init() {}
  /// To the page that is nearest to where it would stop, at most one away from where it began.
  public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
    func page(_ to: CGFloat, _ from: CGFloat, _ v: CGFloat, _ size: CGFloat, _ all: CGFloat) -> CGFloat {
      if size <= 0 { return to }
      let start = (from / size).rounded()
      var p = (to / size).rounded()
      if abs(v) > 200 && p == start { p += v > 0 ? 1 : -1 }
      return max(0, min(min(start + 1, max(start - 1, p)) * size, all - size))
    }
    let c = context, from = c.originalTarget.rect.origin
    if c.axes.contains(.horizontal) {
      let z = c.containerSize.width, all = c.contentSize.width
      if c.scroll?.isTurned == true { target.rect.origin.x = all - z - page(all - z - target.rect.minX, all - z - from.x, -c.velocity.dx, z, all) }
      else { target.rect.origin.x = page(target.rect.minX, from.x, c.velocity.dx, z, all) }
    }
    if c.axes.contains(.vertical) { target.rect.origin.y = page(target.rect.minY, from.y, c.velocity.dy, c.containerSize.height, c.contentSize.height) }
  }
}
public struct ViewAlignedScrollTargetBehavior: ScrollTargetBehavior {
  public struct LimitBehavior: Sendable {
    enum Kind { case automatic, always, alwaysByFew, alwaysByOne, never }
    let kind: Kind
    public static var automatic: LimitBehavior { Self(kind: .automatic) }
    public static var always: LimitBehavior { Self(kind: .always) }
    public static var alwaysByFew: LimitBehavior { Self(kind: .alwaysByFew) }
    public static var alwaysByOne: LimitBehavior { Self(kind: .alwaysByOne) }
    public static var never: LimitBehavior { Self(kind: .never) }
  }
  var limitBehavior: LimitBehavior
  public init(limitBehavior: LimitBehavior = .automatic) { self.limitBehavior = limitBehavior }
  /// To the target view whose leading or top edge is nearest. UNDOCUMENTED how many "a few" are (3), and that automatic does not limit.
  public func updateTarget(_ target: inout ScrollTarget, context c: TargetContext) {
    guard let s = c.scroll else { return }
    let down = !c.axes.contains(.horizontal), isTurned = !down && s.isTurned
    func start(_ r: CGRect) -> CGFloat { down ? r.minY : isTurned ? r.maxX : r.minX }
    let at = start(target.rect), from = start(c.originalTarget.rect)
    let edges = s.targets(toward: at, vertical: down)
    guard !edges.isEmpty else { return }
    func nearest(_ x: CGFloat) -> Int { edges.indices.min { abs(edges[$0] - x) < abs(edges[$1] - x) }! }
    var i = nearest(at)
    let most: Int
    switch limitBehavior.kind { case .always, .alwaysByOne: most = 1; case .alwaysByFew: most = 3; case .automatic, .never: most = .max }
    if most != .max {
      let start = nearest(from), v = down ? c.velocity.dy : c.velocity.dx
      if i == start && abs(v) > 200 { i += v > 0 ? 1 : -1 }
      i = max(0, start - most, min(i, start + most, edges.count - 1))
    }
    if down { target.rect.origin.y = edges[i] } else { target.rect.origin.x = isTurned ? edges[i] - target.rect.width : edges[i] }
  }
}
extension ScrollTargetBehavior where Self == PagingScrollTargetBehavior { @inlinable public static var paging: PagingScrollTargetBehavior { PagingScrollTargetBehavior() } }
extension ScrollTargetBehavior where Self == ViewAlignedScrollTargetBehavior {
  @inlinable public static var viewAligned: ViewAlignedScrollTargetBehavior { ViewAlignedScrollTargetBehavior() }
  @inlinable public static func viewAligned(limitBehavior: ViewAlignedScrollTargetBehavior.LimitBehavior) -> Self { ViewAlignedScrollTargetBehavior(limitBehavior: limitBehavior) }
}
final class _ApxTargetHook: _ApxScrollHook {
  var behavior: (any ScrollTargetBehavior)?
  override func target(_ s: _ApxScrollNode, _ to: CGPoint, velocity v: CGPoint) -> CGPoint {
    guard let behavior else { return to }
    let i = s.covers, now = s.sight
    func rect(_ o: CGPoint) -> CGRect { CGRect(x: o.x + i.leading, y: o.y + i.top, width: now.width, height: now.height) }
    var t = ScrollTarget(rect: rect(to))
    behavior.updateTarget(&t, context: ScrollTargetBehaviorContext(originalTarget: ScrollTarget(rect: rect(s.dragFrom)), velocity: CGVector(dx: v.x * 1000, dy: v.y * 1000), contentSize: s.ui.contentSize, containerSize: now.size, axes: s.axes, scroll: s))
    return s.offset(t.rect, .topLeading)
  }
}
/// Marks the elements of a stack as what a scroll view aligns to.
enum _ApxTargetLayout: _ViewTraitKey { static var defaultValue: Bool { false } }
final class _ApxTargetWrapper: _ApxWrapper { var isOn = true, isWhole = false }
struct _ApxTargetModifier: ViewModifier {
  typealias Body = Never
  let isOn: Bool, isWhole: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxTargetWrapper>.make(m, c, old, cx, new: { _ApxTargetWrapper($0, $1) }, tune: { w, m in w.isOn = m.isOn; w.isWhole = m.isWhole })
  }
}
extension View {
  public func scrollTargetBehavior(_ behavior: some ScrollTargetBehavior) -> some View { hooked(_ApxTargetHook()) { $0.behavior = behavior } }
  public func scrollTargetLayout(isEnabled: Bool = true) -> some View { modifier(_ApxTargetModifier(isOn: isEnabled, isWhole: false)) }
  public func scrollTarget(isEnabled: Bool = true) -> some View { modifier(_ApxTargetModifier(isOn: isEnabled, isWhole: true)) }
}
/// A view of a target layout, with its place in the content.
struct _ApxTarget { let node: _ApxNode, slot: _ApxSlot?; let rect: CGRect
  /// The id of the view, or of its element in a ForEach.
  func named(_ f: (AnyHashable) -> Bool) -> Bool {
    if let slot, slot.source != nil, f(slot.id) { return true }
    var n: _ApxNode? = node
    while let x = n, !(x is _ApxTargetWrapper) {
      if let i = x as? _ApxNamed, f(i.name) { return true }
      if let p = x.parent as? _ApxNamedRows, let i = p.name(of: x), f(i) { return true }
      n = x.above
    }
    return false
  }
}
extension _ApxScrollNode {
  private var layouts: [_ApxTargetWrapper] {
    var out: [_ApxTargetWrapper] = []
    func go(_ n: _ApxNode) {
      for e in n.below { go(e); if let t = e as? _ApxTargetWrapper, t.isOn { out.append(t) } }
    }
    go(self); return out
  }
  /// The views that a target layout has, as far as they are made.
  var targets: [_ApxTarget] {
    layouts.flatMap { w -> [_ApxTarget] in
      func rect(_ n: _ApxNode) -> CGRect { CGRect(origin: origin(of: n), size: n.frame?.size ?? .zero) }
      if w.isWhole { return [_ApxTarget(node: w.inside, slot: nil, rect: rect(w))] }
      var n: _ApxNode = w.inside
      while let i = n as? _ApxWrapper { n = i.inside }
      if let r = n as? _ApxRowsNode { return r.shown.filter { !$0.isHead }.map { _ApxTarget(node: $0.node, slot: $0.slot, rect: rect($0.node)) } }
      return n.children.flatMap(\.elements).filter { $0.frame != nil }.map { _ApxTarget(node: $0, slot: nil, rect: rect($0)) }
    }
  }
  /// The leading edges of targets along the axis, also of rows that are not made, as far as `at`.
  func targets(toward at: CGFloat, vertical: Bool) -> [CGFloat] {
    var out: Set<CGFloat> = []
    for w in layouts {
      var n: _ApxNode = w.inside
      while let i = n as? _ApxWrapper { n = i.inside }
      if !w.isWhole, let r = n as? _ApxRowsNode { let o = origin(ofAbove: r); for f in r.lineStarts { out.insert(f + (vertical ? o.y : o.x)) } }
    }
    for t in targets { out.insert(vertical ? t.rect.minY : isTurned ? t.rect.maxX : t.rect.minX) }
    return out.sorted()
  }
}

// MARK: scrollPosition

public struct ScrollPosition: Equatable, Sendable {
  enum Where: Equatable { case automatic, id, edge(Edge), point(CGPoint) }
  var place: Where = .automatic, id: AnyHashable?, anchor: UnitPoint?
  private var given: (any Hashable & Sendable)? { id.map { unsafeBitCast($0.base as! any Hashable, to: (any Hashable & Sendable).self) } }   // nothing at run time says that a type is Sendable
  /// Counts what the app asks for: the same place asked for twice is two scrolls.
  var number = 0
  nonisolated(unsafe) private static var last = 0
  private mutating func ask(_ w: Where, _ i: AnyHashable? = nil, _ a: UnitPoint? = nil) { Self.last += 1; number = Self.last; place = w; id = i; anchor = a; isPositionedByUser = false }
  public private(set) var isPositionedByUser = false
  public init(idType: (some Hashable & Sendable).Type = Never.self) {}
  public init(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { ask(.id, AnyHashable(id), anchor) }
  public init(idType: (some Hashable & Sendable).Type = Never.self, edge: Edge) { ask(.edge(edge)) }
  public init(idType: (some Hashable & Sendable).Type = Never.self, point: CGPoint) { ask(.point(point)) }
  public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat, y: CGFloat) { ask(.point(CGPoint(x: x, y: y))) }
  public init(idType: (some Hashable & Sendable).Type = Never.self, x: CGFloat) { ask(.point(CGPoint(x: x, y: .nan))) }
  public init(idType: (some Hashable & Sendable).Type = Never.self, y: CGFloat) { ask(.point(CGPoint(x: .nan, y: y))) }
  public mutating func scrollTo(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { ask(.id, AnyHashable(id), anchor) }
  public mutating func scrollTo(edge: Edge) { ask(.edge(edge)) }
  public mutating func scrollTo(point: CGPoint) { ask(.point(point)) }
  public mutating func scrollTo(x: CGFloat, y: CGFloat) { ask(.point(CGPoint(x: x, y: y))) }
  public mutating func scrollTo(x: CGFloat) { ask(.point(CGPoint(x: x, y: .nan))) }
  public mutating func scrollTo(y: CGFloat) { ask(.point(CGPoint(x: .nan, y: y))) }
  public var viewID: (any Hashable & Sendable)? { given }
  public func viewID<T: Hashable & Sendable>(type: T.Type) -> T? { id?.base as? T }
  /// nil once the user has scrolled, as documented.
  public var edge: Edge? { if case .edge(let e) = place, !isPositionedByUser { return e }; return nil }
  public var point: CGPoint? { if case .point(let p) = place, !isPositionedByUser { return p }; return nil }
  public var x: CGFloat? { point.flatMap { $0.x.isNaN ? nil : $0.x } }
  public var y: CGFloat? { point.flatMap { $0.y.isNaN ? nil : $0.y } }
  mutating func moved(to i: AnyHashable?) { id = i; isPositionedByUser = true }
}
extension ScrollPosition: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { a == b && _apxSame(a.id, b.id) } }

/// `scrollPosition(id:)`: brings the view into sight that the app names, and names the one that stands at the anchor.
final class _ApxPositionHook: _ApxScrollHook {
  var anchor: UnitPoint?, tell: (AnyHashable?) -> Void = { _ in }, isOf: (AnyHashable) -> AnyHashable? = { $0 }
  private var known: AnyHashable?
  override var keeps: Bool? { known == nil || isAtEdge ? nil : (anchor?.y ?? 0) > 0.5 || (anchor?.x ?? 0) > 0.5 }
  func want(_ id: AnyHashable?) {
    if id == known { return }
    known = id
    if let id { asked = (.id(id), anchor); start() }
  }
  private var asked: (goal: _ApxScrollNode.Goal, anchor: UnitPoint?)?
  func want(_ g: _ApxScrollNode.Goal, _ a: UnitPoint?) { asked = (g, a); if case .edge = g { isAtEdge = true } else { isAtEdge = false }; start() }
  /// It was sent to an edge and stays there.
  private var isAtEdge = false
  private func start() { if let a = asked, let s = scroll { asked = nil; s.go(a.goal, a.anchor, Transaction.current) } }
  override func entered(_ s: _ApxScrollNode) { super.entered(s); start() }
  var byUser: () -> Void = {}
  override func moved(_ s: _ApxScrollNode) {
    if s.wanted != nil || s.phase == .animating { return }
    if s.phase != .idle { isAtEdge = false; byUser() }
    let sight = s.sight, a = s.context.environment.seen(anchor ?? .topLeading), p = CGPoint(x: sight.minX + sight.width * a.x, y: sight.minY + sight.height * a.y)
    var best: (d: CGFloat, id: AnyHashable)?
    for t in s.targets {
      let q = CGPoint(x: t.rect.minX + t.rect.width * a.x, y: t.rect.minY + t.rect.height * a.y)
      let d = (s.axes.contains(.horizontal) ? abs(q.x - p.x) : 0) + (s.axes.contains(.vertical) ? abs(q.y - p.y) : 0)
      if let b = best, b.d <= d { continue }
      var id: AnyHashable?
      _ = t.named { if let i = isOf($0) { id = i; return true }; return false }
      if let id { best = (d, id) }
    }
    if let best, best.id != known { known = best.id; tell(best.id) }
  }
}
extension View {
  /// UNDOCUMENTED: of the views in sight it is the one that is nearest to the anchor, or without one to the leading top corner.
  public func scrollPosition<ID: Hashable>(id: Binding<ID?>, anchor: UnitPoint? = nil) -> some View {
    let now = id.wrappedValue
    return hooked(_ApxPositionHook()) { h in
      h.anchor = anchor; h.isOf = { $0.base is ID ? $0 : nil }
      h.tell = { id.wrappedValue = $0?.base as? ID }
      h.want(now.map(AnyHashable.init))
    }
  }
  public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> some View { modifier(_ApxPositionModifier(position: position, now: position.wrappedValue, anchor: anchor)) }
}
private final class _ApxNumber { var value = 0 }
private struct _ApxPositionModifier: ViewModifier {
  let position: Binding<ScrollPosition>, now: ScrollPosition, anchor: UnitPoint?
  @State private var done = _ApxNumber()
  func body(content: Content) -> some View {
    content.hooked(_ApxPositionHook()) { [position, now, anchor, done] h in
      h.anchor = anchor
      h.tell = { position.wrappedValue.moved(to: $0) }
      h.byUser = { if !position.wrappedValue.isPositionedByUser { position.wrappedValue.moved(to: position.wrappedValue.id) } }
      if now.number == done.value { return }
      done.value = now.number
      switch now.place {
      case .automatic: break
      case .id: h.want(.id(now.id!), now.anchor ?? anchor)
      case .edge(let e): h.want(.edge(e), nil)
      case .point(let p): h.want(.point(p), nil)
      }
    }
  }
}

// MARK: Seen or not

/// Looks after each move how much of a view can be seen.
final class _ApxVisibilityNode: _ApxNode {
  var threshold = 0.5, action: (Bool) -> Void = { _ in }
  private var was: Bool?
  private final class Hook: _ApxWatcher { weak var node: _ApxVisibilityNode?; override func look() { node?.look() } }
  private let hook = Hook()
  override init(_ cx: _ApxContext) { super.init(cx); hook.node = self; cx.host.watch(hook) }
  override func end() { if isAlive { context.host.unwatch(hook); if was == true { let a = action; context.host.after(.change) { a(false) } } }; super.end() }
  private func look() {
    guard let e = elements.first, let f = e.frame, f.width > 0, f.height > 0 else { return }
    var n = above, s: _ApxScrollNode?
    while let x = n, s == nil { s = x as? _ApxScrollNode; n = x.above }
    guard let s else { return }
    let r = CGRect(origin: s.origin(of: e), size: f.size), i = r.intersection(s.sight), part = i.isNull ? 0 : i.width * i.height / (r.width * r.height)
    let now = part >= threshold && part > 0
    if now != was { let first = was == nil; was = now; if !first || now { let a = action; context.host.after(.change) { a(now) } } }
  }
}
struct _ApxVisibilityModifier: ViewModifier {
  typealias Body = Never
  let threshold: Double, action: (Bool) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxVisibilityNode ?? _ApxVisibilityNode(cx)
    n.context = cx; n.threshold = m.threshold; n.action = m.action
    n.only(c, cx); return n
  }
}
final class _ApxTargetsHook<ID: Hashable>: _ApxScrollHook {
  var threshold = 0.5, action: ([ID]) -> Void = { _ in }
  private var was: [ID]?
  override func moved(_ s: _ApxScrollNode) {
    let sight = s.sight
    let now = s.targets.compactMap { t -> ID? in
      let i = t.rect.intersection(sight), all = t.rect.width * t.rect.height
      guard !i.isNull, all > 0, i.width * i.height / all >= threshold else { return nil }
      var id: ID?
      _ = t.named { id = $0.base as? ID; return id != nil }
      return id
    }
    if now != was { was = now; action(now) }
  }
}
extension View {
  public func onScrollVisibilityChange(threshold: Double = 0.5, _ action: @escaping (Bool) -> Void) -> some View { modifier(_ApxVisibilityModifier(threshold: threshold, action: action)) }
  public func onScrollTargetVisibilityChange<ID: Hashable>(idType: ID.Type, threshold: Double = 0.5, _ action: @escaping ([ID]) -> Void) -> some View {
    hooked(_ApxTargetsHook<ID>()) { $0.threshold = threshold; $0.action = action }
  }
}

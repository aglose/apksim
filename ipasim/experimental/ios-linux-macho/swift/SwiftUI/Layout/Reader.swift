// Where a view is, for code of the app: GeometryReader and its proxy, coordinate spaces, anchors, and the preferences that carry them.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: Coordinate spaces

public enum CoordinateSpace: Hashable {
  case global, local, named(AnyHashable)
  public var isGlobal: Bool { self == .global }
  public var isLocal: Bool { self == .local }
}
extension CoordinateSpace: _ApxComparable {
  static func same(_ a: Self, _ b: Self) -> Bool { if case .named(let x) = a, case .named(let y) = b { return _apxSame(x, y) }; return a == b }
}
public protocol CoordinateSpaceProtocol { var coordinateSpace: CoordinateSpace { get } }
public struct GlobalCoordinateSpace: CoordinateSpaceProtocol { public init() {}; public var coordinateSpace: CoordinateSpace { .global } }
public struct LocalCoordinateSpace: CoordinateSpaceProtocol { public init() {}; public var coordinateSpace: CoordinateSpace { .local } }
public struct NamedCoordinateSpace: CoordinateSpaceProtocol, Equatable { var name: AnyHashable; public var coordinateSpace: CoordinateSpace { .named(name) } }
extension NamedCoordinateSpace: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { _apxSame(a.name, b.name) } }
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
  public static func named(_ name: some Hashable) -> NamedCoordinateSpace { NamedCoordinateSpace(name: AnyHashable(name)) }
  /// The scroll view around, whose content moves in it.
  public static var scrollView: NamedCoordinateSpace { NamedCoordinateSpace(name: AnyHashable(_ApxScrollSpace(axes: [.horizontal, .vertical]))) }
  public static func scrollView(axis: Axis) -> NamedCoordinateSpace { NamedCoordinateSpace(name: AnyHashable(_ApxScrollSpace(axes: axis == .horizontal ? .horizontal : .vertical))) }
}
extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace { public static var local: LocalCoordinateSpace { LocalCoordinateSpace() } }
extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace { public static var global: GlobalCoordinateSpace { GlobalCoordinateSpace() } }
struct _ApxScrollSpace: Hashable { var axes: Axis.Set; func hash(into h: inout Hasher) { h.combine(axes.rawValue) } }

final class _ApxSpaceWrapper: _ApxWrapper { var name: AnyHashable? }
@frozen public struct _CoordinateSpaceModifier<Name: Hashable>: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  public var name: Name
  @inlinable public init(name: Name) { self.name = name }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxSpaceWrapper>.make(m, c, old, cx, new: { _ApxSpaceWrapper($0, $1) }, tune: { w, m in w.name = (m.name as? AnyHashable) ?? AnyHashable(m.name) })
  }
}
extension View {
  public func coordinateSpace<T>(name: T) -> some View where T: Hashable { modifier(_CoordinateSpaceModifier(name: name)) }
  public func coordinateSpace(_ space: NamedCoordinateSpace) -> some View { modifier(_CoordinateSpaceModifier(name: space.name)) }
}

extension _ApxNode {
  /// Where this node was placed, in the window: of one that is only structure, what its elements take together.
  final var frameInWindow: CGRect? {
    var all: CGRect?
    for e in elements { if let f = e.frame { let r = e.inContainer(f); all = all.map { $0.union(r) } ?? r } }
    guard let all, let v = context.host.container else { return all }
    return context.host.platform.inWindow(v, all)
  }
  /// Where the space begins that has this name around the node, in the window: also around the tree that this one stands in (a row, a page).
  final func originInWindow(of name: AnyHashable) -> CGPoint? {
    var n: _ApxNode? = self
    while let x = n {
      if let w = x as? _ApxSpaceWrapper, w.name == name { return w.frameInWindow?.origin }
      if let s = x as? any _ApxScroller, let k = name.base as? _ApxScrollSpace, !s.scrollAxes.isDisjoint(with: k.axes) { return x.frameInWindow?.origin }
      n = x.above ?? x.context.host.owner
    }
    return nil
  }
}

// MARK: GeometryProxy

/// Where the proxy of a node looks. It answers for the time when it is asked, and remembers that it was asked for places outside, as they can
/// change while the node stays as it is.
class _ApxPlace {
  weak var node: _ApxNode?
  fileprivate(set) var asksOutside = false
  init(_ n: _ApxNode) { node = n }
  var rect: CGRect { node.flatMap { $0.elements.first?.frame } ?? .zero }
  /// Of the safe area, top, left, bottom, right; as last asked for.
  private(set) var insets: [CGFloat]?
  func look() -> [CGFloat] { node.flatMap { $0.elements.first }.map { let i = $0.safeAreaInsets(at: rect); return [i.top, i.left, i.bottom, i.right] } ?? [0, 0, 0, 0] }
  func inside() -> [CGFloat] { let i = look(); insets = i; return i }
  func inWindow() -> CGRect { asksOutside = true; return node?.frameInWindow ?? .zero }
}
public struct GeometryProxy {
  let place: _ApxPlace, size_: CGSize
  init(_ p: _ApxPlace) { place = p; size_ = p.rect.size }
  public var size: CGSize { size_ }
  /// How far bars and the like cover the edges that the view reaches.
  public var safeAreaInsets: EdgeInsets {
    let i = place.inside(), mirrored = place.node?.context.environment.layoutDirection == .rightToLeft
    return EdgeInsets(top: i[0], leading: mirrored ? i[3] : i[1], bottom: i[2], trailing: mirrored ? i[1] : i[3])
  }
  public func frame(in space: CoordinateSpace) -> CGRect {
    switch space {
    case .local: return CGRect(origin: .zero, size: size_)
    case .global: return place.inWindow()
    case .named(let n):
      let r = place.inWindow()
      guard let o = place.node?.originInWindow(of: n) else { return r }        // UNDOCUMENTED: a space that is not there is the window
      return r.offsetBy(dx: -o.x, dy: -o.y)
    }
  }
  public func frame<T>(in space: T) -> CGRect where T: CoordinateSpaceProtocol { frame(in: space.coordinateSpace) }
  public func bounds(of space: NamedCoordinateSpace) -> CGRect? {
    let own = place.inWindow()
    var n = place.node
    while let x = n {
      if (x as? _ApxSpaceWrapper)?.name == space.name || (x is any _ApxScroller && space.name.base is _ApxScrollSpace) { return x.frameInWindow?.offsetBy(dx: -own.origin.x, dy: -own.origin.y) }
      n = x.above ?? x.context.host.owner
    }
    return nil
  }
  public subscript<T>(_ anchor: Anchor<T>) -> T { let o = place.inWindow().origin; return anchor._apx.moved(CGPoint(x: -o.x, y: -o.y)) }
}

/// Asked again after each update of the screen while its places outside are of interest: tells when they are others.
final class _ApxPlaceWatcher: _ApxWatcher {
  let place: _ApxPlace, moved: () -> Void
  private var last: CGRect?
  init(_ p: _ApxPlace, _ f: @escaping () -> Void) { place = p; moved = f; super.init() }
  func reset() { last = place.node?.frameInWindow }
  override func look() {
    if !place.asksOutside { return }
    let now = place.node?.frameInWindow
    if now != last { last = now; moved() }
  }
}

// MARK: GeometryReader

/// Takes all the room, and makes its content when it knows how much that is; the content stands in the upper left corner. UNDOCUMENTED: from right to left too. There
/// its coordinate space begins, whose frames an app gives to `offset` and `position`.
@frozen public struct GeometryReader<Content: View>: View {                      // LAYOUT: probed
  public typealias Body = Never
  public var content: (GeometryProxy) -> Content
  @inlinable public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) { self.content = content }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxGeometryReaderNode<Content> ?? _ApxGeometryReaderNode(v.content, cx)
    if n === old && n.context.same(cx) && _apxSame(n.content, v.content) { return n }
    n.context = cx; n.content = v.content
    if n === old { n.changed() }
    return n
  }
}
private struct _ApxReaderLayout: Layout, _ApxAsSeen, _ApxMergesGuides {
  private var stack: ZStackLayout { ZStackLayout(alignment: .topLeading) }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { stack.sizeThatFits(proposal: p, subviews: s) }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { stack.placeSubviews(in: b, proposal: p, subviews: s) }
}
final class _ApxGeometryReaderNode<Content: View>: _ApxNode {
  var content: (GeometryProxy) -> Content
  private lazy var place = _ApxPlace(self)
  private lazy var watcher = _ApxPlaceWatcher(place) { [weak self] in self?.invalidate(Transaction()) }
  private var made: CGSize?                                    // the size that the content was made for
  init(_ c: @escaping (GeometryProxy) -> Content, _ cx: _ApxContext) { content = c; super.init(cx) }
  override var elements: [_ApxNode] { [self] }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  override func measure(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() }
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { nil }
  /// Its content is another one. If it has a size it is made at once, so that all bodies are done before the layout; else with the layout.
  func changed() { if made != nil { update() } }
  override func update() {
    guard let f = frame else { made = nil; return }
    make(); children.first?.place(f, ProposedViewSize(f.size))
  }
  private func make() {
    made = frame?.size
    absorbs = true; defer { absorbs = false }
    let was = children.first, v = _apxTracking(self) { content(GeometryProxy(place)) }
    let n = _ApxLayoutNode.make(_ApxReaderLayout(), v, was, context.inside)
    if n !== was { children = [n]; n.viewsChanged() }
    if place.asksOutside { watcher.reset(); context.host.watch(watcher) }
  }
  override func arrange(_ r: CGRect) {
    if made != r.size || (place.insets != nil && place.insets != place.look()) { make() }
    children.first?.place(r, ProposedViewSize(r.size))
  }
  override func end() { if place.asksOutside { context.host.unwatch(watcher) }; super.end() }
}

/// `onGeometryChange`: the action runs with the first value, and when it is another one.
public struct _GeometryActionModifier<Value: Equatable>: ViewModifier {
  public typealias Body = Never
  public var value: (GeometryProxy) -> Value
  public var action: (Value) -> Void
  nonisolated public init(value: @escaping (GeometryProxy) -> Value, action: @escaping (Value) -> Void) { self.value = value; self.action = action }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxGeometryActionNode.make(m.value, { _, v in m.action(v) }, c, old, cx) }
}
struct _ApxGeometryActionModifier2<Value: Equatable>: ViewModifier {
  typealias Body = Never
  var value: (GeometryProxy) -> Value, action: (Value, Value) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxGeometryActionNode.make(m.value, m.action, c, old, cx) }
}
final class _ApxGeometryActionNode<Value: Equatable>: _ApxNode {
  private final class Watcher: _ApxWatcher {
    weak var node: _ApxGeometryActionNode?
    override func look() { node?.look() }
  }
  var value: ((GeometryProxy) -> Value)?, action: (Value, Value) -> Void = { _, _ in }
  private let watcher = Watcher()
  private var last: Value?
  override init(_ cx: _ApxContext) { super.init(cx); watcher.node = self; cx.host.watch(watcher) }
  override func update() { context.host.schedule(looking: true) }
  func look() {
    guard isAlive, let value, elements.first?.frame != nil else { return }
    let v = _apxTracking(self) { value(GeometryProxy(_ApxPlace(self))) }, was = last
    if v == was { return }
    last = v
    context.host.after(.change) { [weak self] in if let self, self.isAlive { self.action(was ?? v, v) } }
  }
  override func end() { context.host.unwatch(watcher); super.end() }
  static func make<C: View>(_ v: @escaping (GeometryProxy) -> Value, _ a: @escaping (Value, Value) -> Void, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxGeometryActionNode<Value> ?? _ApxGeometryActionNode(cx)
    n.context = cx; n.value = v; n.action = a
    cx.host.schedule(looking: true)
    n.only(c, cx); return n
  }
}
extension View {
  nonisolated public func onGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { modifier(_GeometryActionModifier(value: transform, action: action)) }
  nonisolated public func onGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (GeometryProxy) -> T, action: @escaping (T, T) -> Void) -> some View { modifier(_ApxGeometryActionModifier2(value: transform, action: action)) }
}

// MARK: Anchors

/// A place in some view, which the proxy of another one gives in its own coordinates: `proxy[anchor]`.
@frozen public struct Anchor<Value> {                                            // LAYOUT: probed
  @frozen public struct Source {
    @usableFromInline var _apx: _ApxAnchorSource<Value>
    init(_ s: _ApxAnchorSource<Value>) { _apx = s }
  }
  @usableFromInline var _apx: _ApxAnchor<Value>
  init(_ a: _ApxAnchor<Value>) { _apx = a }
}
/// The value in the coordinates of the window, as it was when the preference was read: it is read after each layout.
@usableFromInline final class _ApxAnchor<Value> {
  let value: Value, move: (Value, CGPoint) -> Value
  init(_ v: Value, _ m: @escaping (Value, CGPoint) -> Value) { value = v; move = m }
  func moved(_ by: CGPoint) -> Value { move(value, by) }
}
/// The value for a view that is at a rectangle.
@usableFromInline final class _ApxAnchorSource<Value> {
  let value: (CGRect) -> Value, move: (Value, CGPoint) -> Value
  init(_ v: @escaping (CGRect) -> Value, _ m: @escaping (Value, CGPoint) -> Value) { value = v; move = m }
  func anchor(_ r: CGRect) -> Anchor<Value> { Anchor(_ApxAnchor(value(r), move)) }
}
extension Anchor: @unchecked Sendable where Value: Sendable {}
extension Anchor: Equatable where Value: Equatable { public static func == (a: Anchor, b: Anchor) -> Bool { a._apx.value == b._apx.value } }
extension Anchor: Hashable where Value: Hashable { public func hash(into h: inout Hasher) { h.combine(_apx.value) } }
extension Anchor: _ApxComparable { static func same(_ a: Anchor, _ b: Anchor) -> Bool { a._apx === b._apx || _apxSame(a._apx.value, b._apx.value) } }
extension Anchor.Source where Value == CGRect {
  public static var bounds: Anchor<CGRect>.Source { .init(_ApxAnchorSource({ $0 }, _apxMove)) }
  public static func rect(_ r: CGRect) -> Anchor<CGRect>.Source { .init(_ApxAnchorSource({ r.offsetBy(dx: $0.minX, dy: $0.minY) }, _apxMove)) }
}
private func _apxMove(_ r: CGRect, _ by: CGPoint) -> CGRect { r.offsetBy(dx: by.x, dy: by.y) }
private func _apxMove(_ p: CGPoint, _ by: CGPoint) -> CGPoint { CGPoint(x: p.x + by.x, y: p.y + by.y) }
extension Anchor.Source where Value == CGPoint {
  public static func point(_ p: CGPoint) -> Anchor<CGPoint>.Source { .init(_ApxAnchorSource({ CGPoint(x: $0.minX + p.x, y: $0.minY + p.y) }, _apxMove)) }
  public static func unitPoint(_ p: UnitPoint) -> Anchor<CGPoint>.Source { .init(_ApxAnchorSource({ CGPoint(x: $0.minX + p.x * $0.width, y: $0.minY + p.y * $0.height) }, _apxMove)) }
  public static var topLeading: Anchor<CGPoint>.Source { unitPoint(.topLeading) }
  public static var top: Anchor<CGPoint>.Source { unitPoint(.top) }
  public static var topTrailing: Anchor<CGPoint>.Source { unitPoint(.topTrailing) }
  public static var leading: Anchor<CGPoint>.Source { unitPoint(.leading) }
  public static var center: Anchor<CGPoint>.Source { unitPoint(.center) }
  public static var trailing: Anchor<CGPoint>.Source { unitPoint(.trailing) }
  public static var bottomLeading: Anchor<CGPoint>.Source { unitPoint(.bottomLeading) }
  public static var bottom: Anchor<CGPoint>.Source { unitPoint(.bottom) }
  public static var bottomTrailing: Anchor<CGPoint>.Source { unitPoint(.bottomTrailing) }
}
extension Anchor.Source {
  public init<T>(_ array: [Anchor<T>.Source]) where Value == [T] {
    self.init(_ApxAnchorSource({ r in array.map { $0._apx.value(r) } }, { v, by in zip(v, array).map { $1._apx.move($0, by) } }))
  }
  public init<T>(_ anchor: Anchor<T>.Source?) where Value == T? {
    self.init(_ApxAnchorSource({ r in anchor?._apx.value(r) }, { v, by in v.flatMap { v in anchor?._apx.move(v, by) } }))
  }
}

/// `anchorPreference`: the value is made when it is read, from where the view is then.
@frozen public struct _AnchorWritingModifier<AnchorValue, Key: PreferenceKey>: ViewModifier {    // LAYOUT: probed
  public typealias Body = Never
  public var anchor: Anchor<AnchorValue>.Source
  public var transform: (Anchor<AnchorValue>) -> Key.Value
  @inlinable public init(anchor: Anchor<AnchorValue>.Source, transform: @escaping (Anchor<AnchorValue>) -> Key.Value) { self.anchor = anchor; self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAnchorNode<Key> ?? _ApxAnchorNode(cx)
    n.write = { v, r in v = m.transform(m.anchor._apx.anchor(r)) }
    n.context = cx; cx.host.schedule(looking: true)
    n.only(c, cx); return n
  }
}
struct _ApxAnchorTransformModifier<AnchorValue, Key: PreferenceKey>: ViewModifier {
  typealias Body = Never
  var anchor: Anchor<AnchorValue>.Source, transform: (inout Key.Value, Anchor<AnchorValue>) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAnchorNode<Key> ?? _ApxAnchorNode(cx)
    n.write = { v, r in m.transform(&v, m.anchor._apx.anchor(r)) }; n.keeps = true
    n.context = cx; cx.host.schedule(looking: true)
    n.only(c, cx); return n
  }
}
final class _ApxAnchorNode<Key: PreferenceKey>: _ApxNode {
  var write: (inout Key.Value, CGRect) -> Void = { _, _ in }, keeps = false
  override init(_ cx: _ApxContext) { super.init(cx); _apxWritten(Key.self) }
  override func preference<P: PreferenceKey>(_ k: P.Type) -> P.Value? {
    guard k == Key.self else { return super.preference(k) }
    guard let r = frameInWindow else { return orLater(nil) }
    var v = keeps ? super.preference(Key.self) ?? Key.defaultValue : Key.defaultValue
    write(&v, r); return (v as! P.Value)
  }
}

// MARK: Views made from a preference

@frozen public struct _OverlayPreferenceModifier<Key: PreferenceKey, Content: View>: ViewModifier {      // LAYOUT: probed
  public typealias Body = Never
  public var transform: (Key.Value) -> Content
  public var alignment: Alignment
  public init(transform: @escaping (Key.Value) -> Content, alignment: Alignment = .center) { self.transform = transform; self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxPreferenceLayer<Key, Content>._apxNode(.init(isBehind: false, alignment: m.alignment, layer: m.transform), c, old, cx)
  }
}
@frozen public struct _BackgroundPreferenceModifier<Key: PreferenceKey, Content: View>: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  public var transform: (Key.Value) -> Content
  public var alignment: Alignment
  public init(transform: @escaping (Key.Value) -> Content, alignment: Alignment = .center) { self.transform = transform; self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxPreferenceLayer<Key, Content>._apxNode(.init(isBehind: true, alignment: m.alignment, layer: m.transform), c, old, cx)
  }
}
/// The layer is made again when the value of the preference below is another one.
struct _ApxPreferenceLayer<Key: PreferenceKey, Layer: View>: ViewModifier {
  typealias Body = Never
  var isBehind: Bool, alignment: Alignment, layer: (Key.Value) -> Layer
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxPreferenceLayerNode<Key, Layer> ?? _ApxPreferenceLayerNode(m, cx)
    n.modifier = m; n.context = cx
    n.show(c); return n
  }
}
final class _ApxPreferenceLayerNode<Key: PreferenceKey, Layer: View>: _ApxNode {
  var modifier: _ApxPreferenceLayer<Key, Layer>
  private struct Shown: View {
    var content: _ViewModifier_Content<EmptyModifier>, layer: Layer?, isBehind: Bool, alignment: Alignment
    typealias Body = Never
    static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
      _ApxLayerWrapper.make(v.layer, behind: v.isBehind, v.content, old, cx, v.alignment) { $0 }
    }
  }
  private var content: _ViewModifier_Content<EmptyModifier>?, value: Key.Value?, reader: _ApxPreferenceReader<Key>?
  init(_ m: _ApxPreferenceLayer<Key, Layer>, _ cx: _ApxContext) {
    modifier = m; super.init(cx)
    let r = _ApxPreferenceReader<Key>(self) { [weak self] v in self?.value = v; self?.invalidate(Transaction()) }
    r.isExact = true
    r.source = { [weak self] in self.map { $0.content(of: $0.children.first) } ?? [] }
    reader = r; cx.host.watch(r)
  }
  /// The preferences of the content, without those of the layer that is made from them.
  private func content(of n: _ApxNode?) -> [_ApxNode] { n?.children ?? [] }
  func show<C: View>(_ c: C) {
    let new = _ViewModifier_Content<EmptyModifier>(c)
    if content?.box.same(new.box) != true { content = new }
    update()
  }
  override func update() {
    guard let content else { return }
    if value == nil { value = Key.defaultValue }
    let layer = _apxTracking(self) { modifier.layer(value!) }
    only(Shown(content: content, layer: layer, isBehind: modifier.isBehind, alignment: modifier.alignment), context)
  }
  override func end() { if let reader { context.host.unwatch(reader) }; reader = nil; super.end() }
}
extension View {
  nonisolated public func overlayPreferenceValue<K: PreferenceKey, V: View>(_ key: K.Type = K.self, alignment: Alignment = .center, @ViewBuilder _ transform: @escaping (K.Value) -> V) -> some View {
    modifier(_OverlayPreferenceModifier<K, V>(transform: transform, alignment: alignment))
  }
  nonisolated public func backgroundPreferenceValue<K: PreferenceKey, V: View>(_ key: K.Type = K.self, alignment: Alignment = .center, @ViewBuilder _ transform: @escaping (K.Value) -> V) -> some View {
    modifier(_BackgroundPreferenceModifier<K, V>(transform: transform, alignment: alignment))
  }
  @inlinable nonisolated public func anchorPreference<A, K: PreferenceKey>(key: K.Type = K.self, value: Anchor<A>.Source, transform: @escaping (Anchor<A>) -> K.Value) -> some View {
    modifier(_AnchorWritingModifier<A, K>(anchor: value, transform: transform))
  }
  nonisolated public func transformAnchorPreference<A, K: PreferenceKey>(key: K.Type = K.self, value: Anchor<A>.Source, transform: @escaping (inout K.Value, Anchor<A>) -> Void) -> some View {
    modifier(_ApxAnchorTransformModifier<A, K>(anchor: value, transform: transform))
  }
}

/// Of the names that apps have for `overlayPreferenceValue`. What is in them is not known yet: they show nothing and say so.
public struct _PreferenceValue<Key: PreferenceKey> { var _apx = 0 }
public struct _PreferenceReadingView<Key: PreferenceKey, Content: View>: View {
  public typealias Body = Never
  var _apx = 0
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxGap("_PreferenceReadingView"); return EmptyView._apxNode(EmptyView(), old, cx) }
}

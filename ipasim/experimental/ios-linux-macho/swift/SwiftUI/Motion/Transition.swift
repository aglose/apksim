// Views that come and go within an animated change. DESIGN.md, 4: a list node (an `if`, a ForEach, an `id`) asks `_ApxComing` and `_ApxGoing`.
//
// A transition is a view around its content in a phase. For a child that comes, that view is made in the phase before, laid out, and brought
// to `identity` with the animation. A child that goes leaves the layout at once; what it has on the screen stays there, in the coordinates of
// the nearest view above, until the animations of its last phase are over.
import Foundation

@frozen public enum TransitionPhase: Hashable, Sendable {
  case willAppear, identity, didDisappear
  public var isIdentity: Bool { self == .identity }
  public var value: Double { self == .willAppear ? -1 : self == .identity ? 0 : 1 }
}
public struct TransitionProperties: Sendable {
  public var hasMotion: Bool
  public init(hasMotion: Bool = true) { self.hasMotion = hasMotion }
}
@MainActor @preconcurrency public protocol Transition {
  associatedtype Body: View
  @ViewBuilder func body(content: Content, phase: TransitionPhase) -> Body
  static var properties: TransitionProperties { get }
  typealias Content = PlaceholderContentView<Self>
}
extension Transition {
  public static var properties: TransitionProperties { TransitionProperties() }
  nonisolated public func animation(_ animation: Animation?) -> some Transition { _ApxAnimatedTransition(base: self, animation: animation) }
  nonisolated public func combined<T: Transition>(with other: T) -> some Transition { _ApxCombinedTransition(a: self, b: other) }
  nonisolated public func apply<V: View>(content: V, phase: TransitionPhase) -> some View { _ApxTransitionView(transition: self, phase: phase, content: content) }
}
struct _ApxTransitionView<T: Transition, C: View>: View {
  var transition: T, phase: TransitionPhase, content: C
  var body: some View { transition.body(content: PlaceholderContentView(content: content), phase: phase) }
}
struct _ApxAnimatedTransition<T: Transition>: Transition {
  var base: T, animation: Animation?
  func body(content: Content, phase: TransitionPhase) -> some View {
    _ApxTransitionView(transition: base, phase: phase, content: PlaceholderContentView<T>(content: content, passes: true)).modifier(_ApxAlwaysAnimation(animation: animation))
  }
}
struct _ApxCombinedTransition<A: Transition, B: Transition>: Transition {
  var a: A, b: B
  func body(content: Content, phase: TransitionPhase) -> some View { _ApxTransitionView(transition: b, phase: phase, content: _ApxTransitionView(transition: a, phase: phase, content: content)) }
}

// MARK: The transitions there are

public struct IdentityTransition: Transition { public init() {}; public func body(content: Content, phase: TransitionPhase) -> some View { content } }
public struct OpacityTransition: Transition {
  public init() {}
  public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(_ApxMotion(opacity: phase.isIdentity ? 1 : 0)) }
  public static var properties: TransitionProperties { TransitionProperties(hasMotion: false) }
}
public struct MoveTransition: Transition {
  public var edge: Edge
  public init(edge: Edge) { self.edge = edge }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(_ApxMotion(by: phase.isIdentity ? .zero : .towards(edge))) }
}
/// In from the edge and out at the other one, fading.
public struct PushTransition: Transition {
  public var edge: Edge
  public init(edge: Edge) { self.edge = edge }
  public func body(content: Content, phase: TransitionPhase) -> some View {
    content.modifier(_ApxMotion(opacity: phase.isIdentity ? 1 : 0, by: UnitPoint.towards(edge).times(-phase.value)))
  }
}
public struct SlideTransition: Transition {
  public init() {}
  public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(_ApxMotion(by: UnitPoint.towards(.trailing).times(phase.value))) }
}
public struct ScaleTransition: Transition {
  public var scale: Double, anchor: UnitPoint
  public init(_ scale: Double, anchor: UnitPoint = .center) { self.scale = scale; self.anchor = anchor }
  /// UNDOCUMENTED: no less than a hundred-thousandth, as a view of no size has no way back.
  public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(_ApxMotion(scale: phase.isIdentity ? 1 : max(scale, 1e-5), anchor: anchor)) }
}
public struct OffsetTransition: Transition {
  public var offset: CGSize
  public init(_ offset: CGSize) { self.offset = offset }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(_ApxMotion(offset: phase.isIdentity ? .zero : offset)) }
}
public struct AsymmetricTransition<Insertion: Transition, Removal: Transition>: Transition {
  public var insertion: Insertion, removal: Removal
  public init(insertion: Insertion, removal: Removal) { self.insertion = insertion; self.removal = removal }
  public func body(content: Content, phase: TransitionPhase) -> some View {
    _ApxTransitionView(transition: removal, phase: phase == .willAppear ? .identity : phase,
                       content: _ApxTransitionView(transition: insertion, phase: phase == .didDisappear ? .identity : phase, content: content))
  }
}
/// Blurred, smaller and transparent. UNDOCUMENTED: by how much.
public struct BlurReplaceTransition: Transition {
  public struct Configuration: Equatable, Sendable {
    let up: Bool
    public static let downUp = Configuration(up: false), upUp = Configuration(up: true)
  }
  public var configuration: Configuration
  public init(configuration: Configuration) { self.configuration = configuration }
  public func body(content: Content, phase: TransitionPhase) -> some View {
#if canImport(UIKit)
    let content = content.blur(radius: phase.isIdentity ? 0 : 10)   // the native tests are built without effects
#endif
    return content.modifier(_ApxMotion(opacity: phase.isIdentity ? 1 : 0, scale: phase.isIdentity ? 1 : configuration.up && phase == .didDisappear ? 1.2 : 0.8))
  }
}
extension Transition where Self == IdentityTransition { @inlinable public static var identity: IdentityTransition { IdentityTransition() } }
extension Transition where Self == OpacityTransition { @inlinable public static var opacity: OpacityTransition { OpacityTransition() } }
extension Transition where Self == SlideTransition { @inlinable public static var slide: SlideTransition { SlideTransition() } }
extension Transition where Self == MoveTransition { @inlinable public static func move(edge: Edge) -> Self { MoveTransition(edge: edge) } }
extension Transition where Self == PushTransition { @inlinable public static func push(from edge: Edge) -> Self { PushTransition(edge: edge) } }
extension Transition where Self == OffsetTransition {
  @inlinable public static func offset(_ offset: CGSize) -> Self { OffsetTransition(offset) }
  @inlinable public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> Self { OffsetTransition(CGSize(width: x, height: y)) }
}
extension Transition where Self == ScaleTransition {
  @inlinable public static var scale: ScaleTransition { ScaleTransition(1e-5) }
  @inlinable public static func scale(_ scale: Double, anchor: UnitPoint = .center) -> Self { ScaleTransition(scale, anchor: anchor) }
}
extension Transition where Self == BlurReplaceTransition {
  @inlinable public static var blurReplace: BlurReplaceTransition { BlurReplaceTransition(configuration: .downUp) }
  @inlinable public static func blurReplace(_ config: BlurReplaceTransition.Configuration = .downUp) -> Self { BlurReplaceTransition(configuration: config) }
}
extension UnitPoint {
  static func towards(_ e: Edge) -> UnitPoint {
    switch e {
    case .top: return UnitPoint(x: 0, y: -1)
    case .bottom: return UnitPoint(x: 0, y: 1)
    case .leading: return UnitPoint(x: -1, y: 0)
    case .trailing: return UnitPoint(x: 1, y: 0)
    }
  }
  func times(_ k: Double) -> UnitPoint { UnitPoint(x: x * CGFloat(k), y: y * CGFloat(k)) }
}

@frozen public struct AnyTransition {                                            // LAYOUT: probed
  @usableFromInline class Box {
    var animates: Bool { false }
    func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView { c }
  }
  final class Of<T: Transition>: Box {
    let t: T
    init(_ v: T) { t = v }
    override func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView { AnyView(_ApxTransitionView(transition: t, phase: p, content: c)) }
  }
  private final class Both: Box {
    let a: Box, b: Box
    init(_ x: Box, _ y: Box) { a = x; b = y }
    override var animates: Bool { a.animates || b.animates }
    override func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView { b.view(p, a.view(p, c)) }
  }
  private final class Sides: Box {
    let a: Box, b: Box
    init(_ x: Box, _ y: Box) { a = x; b = y }
    override var animates: Bool { a.animates || b.animates }
    override func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView { b.view(p == .willAppear ? .identity : p, a.view(p == .didDisappear ? .identity : p, c)) }
  }
  private final class Animated: Box {
    let a: Box, by: Animation?
    init(_ x: Box, _ y: Animation?) { a = x; by = y }
    override var animates: Bool { by != nil }
    override func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView {
      AnyView(a.view(p, AnyView(PlaceholderContentView<Never>(content: c, passes: true))).modifier(_ApxAlwaysAnimation(animation: by)))
    }
  }
  private final class Modified<M: ViewModifier>: Box {
    let active: M, identity: M
    init(_ x: M, _ y: M) { active = x; identity = y }
    override func view(_ p: TransitionPhase, _ c: AnyView) -> AnyView { AnyView(c.modifier(p.isIdentity ? identity : active)) }
  }
  let box: Box
  private init(box b: Box) { box = b }
  public init<T: Transition>(_ transition: T) { box = Of(transition) }
  public static let identity = AnyTransition(IdentityTransition())
  public static let opacity = AnyTransition(OpacityTransition())
  public static var slide: AnyTransition { AnyTransition(SlideTransition()) }
  public static var scale: AnyTransition { AnyTransition(ScaleTransition(0)) }
  public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition { AnyTransition(ScaleTransition(Double(scale), anchor: anchor)) }
  public static func move(edge: Edge) -> AnyTransition { AnyTransition(MoveTransition(edge: edge)) }
  public static func push(from edge: Edge) -> AnyTransition { AnyTransition(PushTransition(edge: edge)) }
  public static func offset(_ offset: CGSize) -> AnyTransition { AnyTransition(OffsetTransition(offset)) }
  public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { offset(CGSize(width: x, height: y)) }
  public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition { AnyTransition(box: Sides(insertion.box, removal.box)) }
  public static func modifier<E: ViewModifier>(active: E, identity: E) -> AnyTransition { AnyTransition(box: Modified(active, identity)) }
  public func combined(with other: AnyTransition) -> AnyTransition { AnyTransition(box: Both(box, other.box)) }
  public func animation(_ animation: Animation?) -> AnyTransition { AnyTransition(box: Animated(box, animation)) }
}
public struct TransitionTraitKey: _ViewTraitKey { public static var defaultValue: AnyTransition { .opacity } }
extension View {
  @inlinable nonisolated public func transition(_ t: AnyTransition) -> some View { _trait(TransitionTraitKey.self, t) }
  nonisolated public func transition<T: Transition>(_ transition: T) -> some View { _trait(TransitionTraitKey.self, AnyTransition(transition)) }
}

// MARK: What they do to a view: it is drawn elsewhere, smaller or fainter, and the layout does not know

struct _ApxMotion: ViewModifier, Animatable {
  typealias Body = Never
  /// `by`: in parts of the view's own size.
  var opacity = 1.0, scale = 1.0, anchor = UnitPoint.center, by = UnitPoint.zero, offset = CGSize.zero
  /// How far it is in the place that `other` gives for its own, both on the screen: 1 is there, with that one's size.
  var away = 0.0, other: (@MainActor (CGRect) -> CGRect?)?
  var animatableData: AnimatablePair<AnimatablePair<Double, AnimatablePair<Double, Double>>, AnimatablePair<UnitPoint.AnimatableData, CGSize.AnimatableData>> {
    get { .init(.init(opacity, .init(scale, away)), .init(by.animatableData, offset.animatableData)) }
    set { opacity = newValue.first.first; scale = newValue.first.second.first; away = newValue.first.second.second; by.animatableData = newValue.second.first; offset.animatableData = newValue.second.second }
  }
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxBoxModifier._apxNode(_ApxBoxModifier(), ModifiedContent(content: c, modifier: _ApxMotionInside(m: m)), old, cx)
  }
}
/// The inner one of two views. The outer one has the frame, which may be animated for reasons of its own.
private struct _ApxMotionInside: ViewModifier, Animatable {
  typealias Body = Never
  var m: _ApxMotion
  var animatableData: _ApxMotion.AnimatableData { get { m.animatableData } set { m.animatableData = newValue } }
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxMotionWrapper>.make(m, c, old, cx, new: { _ApxMotionWrapper($0, $1) }, tune: { w, m in w.motion = m.m; w.show() })
  }
}
private final class _ApxMotionWrapper: _ApxBoxWrapper {
  var motion = _ApxMotion(), size = CGSize.zero
  override func arrange(_ r: CGRect) { size = r.size; show(); inside.place(CGRect(origin: .zero, size: r.size), asked) }
  func show() {
    let left: CGFloat = context.environment.layoutDirection == .rightToLeft ? -1 : 1
    var from = CGPoint.zero, scale = motion.scale
    if motion.away != 0, size.width > 0, size.height > 0, let r = ui.seat(size) {
      if let o = motion.other?(r) { from = CGPoint(x: (o.midX - r.midX) * motion.away, y: (o.midY - r.midY) * motion.away); scale *= pow(sqrt(o.width * o.height / (r.width * r.height)), motion.away) }
    }
    ui.show(CGRect(x: (motion.by.x * size.width + motion.offset.width) * left + from.x, y: motion.by.y * size.height + motion.offset.height + from.y, width: size.width, height: size.height),
            opacity: motion.opacity, scale: scale, anchor: context.environment.seen(motion.anchor))
  }
}
/// A view around an element that nobody sees: what is in it moves with it.
class _ApxBoxWrapper: _ApxWrapper {
  let ui = _ApxBox()
  override var view: _ApxView? { ui }
}
struct _ApxBoxModifier: ViewModifier {
  typealias Body = Never
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxBoxWrapper>.make(m, c, old, cx, new: { _ApxBoxWrapper($0, $1) }, tune: { _, _ in })
  }
}
extension View {
  /// What is in the view moves with it as one, instead of each part from where it was on the screen.
  nonisolated public func geometryGroup() -> some View { modifier(_ApxBoxModifier()) }
}

// MARK: Coming and going

/// The place of a child in the view of its transition. It stays in the list that made it, and on its way out it is here.
struct _ApxHole: View {
  typealias Body = Never
  let node: _ApxNode
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if let n = old as? _ApxHoleNode, n.content === v.node { n.context = cx; return n }
    return _ApxHoleNode(v.node, cx)
  }
}
final class _ApxHoleNode: _ApxNode {
  let content: _ApxNode
  init(_ n: _ApxNode, _ cx: _ApxContext) { content = n; super.init(cx); n.cover = self }
  override var elements: [_ApxNode] { content.elements }
  override var drawn: [_ApxNode] { [content] }
}
/// The view of a transition around a child of `owner`.
final class _ApxTransit {
  let transition: AnyTransition, child: _ApxNode
  private(set) var node: _ApxNode
  /// Gone when the list itself was taken away while its child was still leaving.
  weak var owner: _ApxListNode?
  unowned(unsafe) let host: _ApxHost
  init(_ t: AnyTransition, _ c: _ApxNode, _ o: _ApxListNode, _ p: TransitionPhase) {
    transition = t; child = c; owner = o; host = o.context.host
    node = AnyView._apxNode(t.box.view(p, AnyView(_ApxHole(node: c))), nil, o.context.inside)
    node.parent = o
  }
  func go(_ p: TransitionPhase) { node = AnyView._apxNode(transition.box.view(p, AnyView(_ApxHole(node: child))), node, node.context) }
}
/// What is on its way out.
final class _ApxGhost {
  let transit: _ApxTransit
  private let places: [(CGRect, ProposedViewSize)]
  /// The node whose view it is in, nil for the host's own, and the view that it comes after there.
  weak var container: _ApxNode?
  let isOutermost: Bool
  private(set) weak var before: _ApxView?
  private(set) var isGone = false
  /// Set for the layout with which it goes to its last phase.
  var leaves: Transaction?
  init(_ t: _ApxTransit, _ p: [(CGRect, ProposedViewSize)], _ c: _ApxNode?, _ b: _ApxView?) { transit = t; places = p; container = c; isOutermost = c == nil; before = b; leave(t.child) }
  private func leave(_ n: _ApxNode) { (n as? _ApxMatchWrapper)?.leave(); for c in n.below { leave(c) } }
  func place() {
    // It stays where it was: a lazy stack that finds itself to be larger than that asks for no other layout, which would be the same again.
    transit.node.absorbs = true; defer { transit.node.absorbs = false }
    let e = transit.node.elements
    if e.count == places.count { for (n, p) in zip(e, places) { n.place(p.0, p.1) }; return }
    let r = places.dropFirst().reduce(places[0].0) { $0.union($1.0) }
    for n in e { n.place(r) }
  }
  func end() {
    if isGone { return }
    isGone = true
    let h = transit.host
    transit.node.end(); transit.child.end()
    h.ghosts.removeAll { $0 === self }
    if isOutermost || container != nil { h.viewsChanged(container) }
  }
}

extension _ApxListNode {
  /// Called with the children that come and go in one change, before the list has the new ones.
  func change(to new: [_ApxNode]) {
    guard !context.rowsOnDemand else { return }
    let t = nodeTransaction
    let stays = Set(new.map(ObjectIdentifier.init)), was = Set(children.map(ObjectIdentifier.init))
    for c in children where !stays.contains(ObjectIdentifier(c)) { leave(c, t) }
    for c in new where !was.contains(ObjectIdentifier(c)) { come(c, t) }
  }
  private func come(_ c: _ApxNode, _ t: Transaction) {
    c.parent = self
    guard let e = c.elements.first else { return }
    let by = e.trait(TransitionTraitKey.self) ?? .opacity
    if t.animation == nil && !by.box.animates { return }
    let transit = _ApxTransit(by, c, self, .willAppear)
    transits[ObjectIdentifier(c)] = transit
    context.host.follow(t) { [weak transit] in if let transit, transit.child.isAlive { transit.go(.identity) } }
  }
  private func leave(_ c: _ApxNode, _ t: Transaction) {
    let known = transits.removeValue(forKey: ObjectIdentifier(c)), shown = known?.node.elements ?? c.elements, host = context.host
    guard let e = shown.first else { return }
    let by = known?.transition ?? e.trait(TransitionTraitKey.self) ?? .opacity
    let places = shown.compactMap { n in n.frame.map { ($0, n.asked) } }
    if (t.animation == nil && !by.box.animates) || places.count != shown.count { known?.node.end(); return }
    var views: [_ApxView] = []
    for n in shown { n.collect(&views) }
    var n: _ApxNode? = self
    while let x = n, x.view == nil { n = x.above }
    let all = n?.given ?? host.given, at = views.first.flatMap { v in all.firstIndex { $0 === v } }
    if views.isEmpty { known?.node.end(); return }
    let transit = known ?? host.still { _ApxTransit(by, c, self, .identity) }
    c.parent = transit.node                                 // out of the list, which ends only what is still its own
    let ghost = _ApxGhost(transit, places, n, at.flatMap { $0 > 0 ? all[$0 - 1] : nil })
    host.ghosts.append(ghost)
    host.viewsChanged(n)
    var out = t
    out.groups.append(_ApxAnimationGroup(removal: true) { [weak ghost] in ghost?.end() })
    let g = out.groups.last!
    host.follow(out) { [weak ghost] in if let ghost, !ghost.isGone { ghost.leaves = out; ghost.transit.go(.didDisappear) } }
    g.close()
  }
}

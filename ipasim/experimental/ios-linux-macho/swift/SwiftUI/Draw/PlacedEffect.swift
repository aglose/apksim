// Effects that depend on where a view is: `visualEffect` and `scrollTransition`. The layout does not know of them.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// Asks for its effect after each layout, and when the view has moved with what is around it.
final class _ApxPlacedEffect: _ApxEffect {
  var show: (_ApxPlacedEffect) -> Void = { _ in }
  private func showNow() { _apxTracking(self) { show(self) } }
  override func update() { if frame != nil { showNow() } }
  private(set) lazy var place = _ApxPlace(self)
  private lazy var watcher = _ApxPlaceWatcher(place) { [weak self] in self?.showNow() }
  override func arrange(_ r: CGRect) {
    super.arrange(r)
    context.host.watch(watcher)
    showNow(); watcher.reset()
  }
  override func end() { if isAlive { context.host.unwatch(watcher) }; super.end() }
  static func make<M: ViewModifier, C: View>(_ m: M, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ f: @escaping (_ApxPlacedEffect, M) -> Void) -> _ApxNode {
    _ApxEachNode<M, _ApxPlacedEffect>.make(m, c, old, cx, new: { _ApxPlacedEffect($0, $1) }, tune: { w, m in w.show = { f($0, m) }; w.update() })
  }
}

private struct _ApxVisualEffectModifier<E: VisualEffect>: ViewModifier {
  typealias Body = Never
  let effect: @Sendable (EmptyVisualEffect, GeometryProxy) -> E
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxPlacedEffect.make(m, c, old, cx) { w, m in let p = GeometryProxy(w.place); w.show(m.effect(EmptyVisualEffect(), p), p.size) }
  }
}

@frozen public enum ScrollTransitionPhase: Hashable, Sendable {
  case topLeading, identity, bottomTrailing
  public var isIdentity: Bool { self == .identity }
  public var value: Double { switch self { case .topLeading: return -1; case .identity: return 0; case .bottomTrailing: return 1 } }
}
public struct ScrollTransitionConfiguration: Sendable {
  enum Kind: Sendable { case still, interactive(UnitCurve), animated(Animation) }
  let kind: Kind
  var threshold = Threshold.visible
  public static func animated(_ animation: Animation = .default) -> ScrollTransitionConfiguration { Self(kind: .animated(animation), threshold: .visible(0.5)) }   // UNDOCUMENTED: half of it
  public static let animated: ScrollTransitionConfiguration = .animated()
  public static func interactive(timingCurve: UnitCurve = .easeInOut) -> ScrollTransitionConfiguration { Self(kind: .interactive(timingCurve)) }
  public static let interactive: ScrollTransitionConfiguration = .interactive()
  public static let identity = ScrollTransitionConfiguration(kind: .still)
  public func animation(_ animation: Animation) -> ScrollTransitionConfiguration { if case .animated = kind { return Self(kind: .animated(animation), threshold: threshold) }; return self }
  public func threshold(_ threshold: Threshold) -> ScrollTransitionConfiguration { Self(kind: kind, threshold: threshold) }
  /// How much of the view has to be in sight for `identity`.
  public struct Threshold: Sendable {
    let amount: Double, inset: CGFloat
    /// In the middle, whatever is seen of it.
    var isCentered = false
    public static let visible = Threshold(amount: 1, inset: 0)
    public static let hidden = Threshold(amount: 0, inset: 0)
    public static var centered: Threshold { Threshold(amount: 1, inset: 0, isCentered: true) }
    public static func visible(_ amount: Double) -> Threshold { Threshold(amount: amount, inset: 0) }
    public func inset(by distance: Double) -> Threshold { Threshold(amount: amount, inset: inset + CGFloat(distance), isCentered: isCentered) }
    public func interpolated(towards other: Threshold, amount t: Double) -> Threshold { Threshold(amount: amount + (other.amount - amount) * t, inset: inset + (other.inset - inset) * CGFloat(t), isCentered: isCentered) }
  }
}
extension _ApxVisualStep {
  /// `t` of the way from `a` to `b`, two answers of one closure.
  static func between(_ a: _ApxVisualStep, _ b: _ApxVisualStep, _ t: Double) -> _ApxVisualStep {
    func f(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
    func f(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(t) }
    func f(_ x: CGSize, _ y: CGSize) -> CGSize { CGSize(width: f(x.width, y.width), height: f(x.height, y.height)) }
    func f(_ x: UnitPoint, _ y: UnitPoint) -> UnitPoint { UnitPoint(x: f(x.x, y.x), y: f(x.y, y.y)) }
    switch (a, b) {
    case (.opacity(let x), .opacity(let y)): return .opacity(f(x, y))
    case (.offset(let x), .offset(let y)): return .offset(f(x, y))
    case (.scale(let x, let p), .scale(let y, let q)): return .scale(f(x, y), f(p, q))
    case (.rotation(let x, let p), .rotation(let y, let q)): return .rotation(f(x, y), f(p, q))
    case (.turn(let x, let u, let p, let z, let e), .turn(let y, let v, let q, let w, let g)): return .turn(f(x, y), u + (v - u) * t, f(p, q), f(z, w), f(e, g))
    case (.blur(let x, let o), .blur(let y, let p)): return .blur(f(x, y), o || p)
    case (.matrix(let x), .matrix(let y)): return .matrix(zip(x, y).map { f($0, $1) })
    default: return t < 1 ? a : b
    }
  }
}
private struct _ApxScrollTransitionModifier<E: VisualEffect>: ViewModifier {
  typealias Body = Never
  let top: ScrollTransitionConfiguration, bottom: ScrollTransitionConfiguration, axis: Axis?, transition: @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> E
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxPlacedEffect.make(m, c, old, cx) { w, m in m.show(w) }
  }
  private func show(_ w: _ApxPlacedEffect) {
    var n: _ApxNode? = w.above
    while let x = n, !(x is any _ApxScroller) { n = x.above ?? x.context.host.owner }
    let size = w.frame?.size ?? .zero
    guard let s = n as? any _ApxScroller, let all = s.frameInWindow else { w.show(transition(EmptyVisualEffect(), .identity), size); return }
    let own = w.place.inWindow(), room = s.containerSize
    // What covers the scroll view (bars) stands at its upper edge.
    let sight = CGRect(x: all.minX, y: all.maxY - room.height, width: room.width, height: room.height)
    let vertical = (axis ?? (s.scrollAxes.contains(.vertical) ? .vertical : .horizontal)) == .vertical
    let (from, to, a, b) = vertical ? (sight.minY, sight.maxY, own.minY, own.maxY) : (sight.minX, sight.maxX, own.minX, own.maxX)
    let atTop = a + b < from + to, c = atTop ? top : bottom, length = max(b - a, 1), t = c.threshold
    // 0: as it is; 1: all of the transition.
    let away: Double
    if t.isCentered { away = min(1, Double(abs((a + b) - (from + to)) / 2 / length)) } else {
      let seen = Double(max(0, atTop ? b - from - t.inset : to - t.inset - a) / length)
      away = t.amount <= 0 ? (seen > 0 ? 0 : 1) : max(0, 1 - seen / t.amount)
    }
    let side: ScrollTransitionPhase = atTop ? .topLeading : .bottomTrailing
    func show(_ v: Double) {
      let still = E._apxPart(transition(EmptyVisualEffect(), .identity)), moved = E._apxPart(transition(EmptyVisualEffect(), v < 0 ? .topLeading : .bottomTrailing))
      w.show(steps: zip(still, moved).map { .between($0, $1, abs(v)) }, size)
    }
    let sign: Double = atTop ? -1 : 1
    switch c.kind {
    case .still: w.show(transition(EmptyVisualEffect(), .identity), size)
    case .interactive(let curve): show(sign * curve.value(at: min(1, away)))
    case .animated(let animation):
      let goal = away > 0 ? side.value : 0
      w.fade(9, to: [goal], Transaction(animation: animation)) { show($0[0]) }
    }
  }
}
extension View {
  nonisolated public func visualEffect<E: VisualEffect>(_ effect: @escaping @Sendable (EmptyVisualEffect, GeometryProxy) -> E) -> some View { modifier(_ApxVisualEffectModifier(effect: effect)) }
  nonisolated public func scrollTransition<V: VisualEffect>(_ configuration: ScrollTransitionConfiguration = .interactive, axis: Axis? = nil, transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> V) -> some View {
    modifier(_ApxScrollTransitionModifier(top: configuration, bottom: configuration, axis: axis, transition: transition))
  }
  nonisolated public func scrollTransition<V: VisualEffect>(topLeading: ScrollTransitionConfiguration, bottomTrailing: ScrollTransitionConfiguration, axis: Axis? = nil, transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> V) -> some View {
    modifier(_ApxScrollTransitionModifier(top: topLeading, bottom: bottomTrailing, axis: axis, transition: transition))
  }
}
#endif

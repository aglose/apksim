// Animations: how a change is spread over time. Each one is a `CustomAnimation`, ours like the app's: it is asked at a time how much of the
// change is there. Motion/Animator.swift runs them.
import Foundation

public protocol CustomAnimation: Hashable, Sendable {
  /// `value` is the whole change; nil: it is over, and all of it is there.
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V?
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V?
  /// Asked of a new one while `previous` runs: whether it goes on from there with a state of its own, which it puts into `context`.
  func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool
}
extension CustomAnimation {
  public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { nil }
  public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { false }
}
public protocol AnimationStateKey { associatedtype Value; static var defaultValue: Value { get } }
/// What one animation of one value keeps from frame to frame.
public struct AnimationState<Value: VectorArithmetic> {                          // LAYOUT: apps ask the library for it
  private var values: [ObjectIdentifier: Any] = [:]
  public init() {}
  public subscript<K: AnimationStateKey>(key: K.Type) -> K.Value {
    get { values[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue }
    set { values[ObjectIdentifier(key)] = newValue }
  }
}
public struct AnimationContext<Value: VectorArithmetic> {                        // LAYOUT: apps ask the library for it
  public var state: AnimationState<Value>
  /// Set by the animation: what is left does not count for those who wait for its end.
  public var isLogicallyComplete = false
  public internal(set) var environment: EnvironmentValues
  init(state: AnimationState<Value> = .init(), environment: EnvironmentValues) { self.state = state; self.environment = environment }
  public func withState<T>(_ state: AnimationState<T>) -> AnimationContext<T> {
    var c = AnimationContext<T>(state: state, environment: environment)
    c.isLogicallyComplete = isLogicallyComplete; return c
  }
}

@frozen public struct Animation: Equatable, Sendable {                           // LAYOUT: probed
  @usableFromInline class Box: @unchecked Sendable {
    func animate<V: VectorArithmetic>(_ v: V, _ t: Double, _ c: inout AnimationContext<V>) -> V? { fatalError() }
    func velocity<V: VectorArithmetic>(_ v: V, _ t: Double, _ c: AnimationContext<V>) -> V? { fatalError() }
    func merges<V: VectorArithmetic>(_ p: Animation, _ v: V, _ t: Double, _ c: inout AnimationContext<V>) -> Bool { fatalError() }
    var base: any CustomAnimation { fatalError() }
    func same(_ o: Box) -> Bool { fatalError() }
  }
  final class Of<A: CustomAnimation>: Box, @unchecked Sendable {
    let a: A
    init(_ v: A) { a = v }
    override func animate<V: VectorArithmetic>(_ v: V, _ t: Double, _ c: inout AnimationContext<V>) -> V? { a.animate(value: v, time: t, context: &c) }
    override func velocity<V: VectorArithmetic>(_ v: V, _ t: Double, _ c: AnimationContext<V>) -> V? { a.velocity(value: v, time: t, context: c) }
    override func merges<V: VectorArithmetic>(_ p: Animation, _ v: V, _ t: Double, _ c: inout AnimationContext<V>) -> Bool { a.shouldMerge(previous: p, value: v, time: t, context: &c) }
    override var base: any CustomAnimation { a }
    override func same(_ o: Box) -> Bool { (o as? Of<A>).map { _apxSame($0.a, a) } ?? false }
  }
  let box: Box
  public init<A: CustomAnimation>(_ base: A) { box = Of(base) }
  public static func == (a: Animation, b: Animation) -> Bool { a.box === b.box || a.box.same(b.box) }
  public var base: any CustomAnimation { box.base }

  public func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { box.animate(value, time, &context) }
  public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { box.velocity(value, time, context) }
  public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { box.merges(previous, value, time, &context) }

  /// UNDOCUMENTED: that the default is the spring without bounce is documented from iOS 17 on; how long the curves are without a duration is not.
  public static let `default` = Animation.smooth
  public static func linear(duration: TimeInterval) -> Animation { Animation(_ApxCurve(curve: .linear, duration: duration)) }
  public static let linear = Animation.linear(duration: 0.35)
  public static func easeIn(duration: TimeInterval) -> Animation { Animation(_ApxCurve(curve: .easeIn, duration: duration)) }
  public static let easeIn = Animation.easeIn(duration: 0.35)
  public static func easeOut(duration: TimeInterval) -> Animation { Animation(_ApxCurve(curve: .easeOut, duration: duration)) }
  public static let easeOut = Animation.easeOut(duration: 0.35)
  public static func easeInOut(duration: TimeInterval) -> Animation { Animation(_ApxCurve(curve: .easeInOut, duration: duration)) }
  public static let easeInOut = Animation.easeInOut(duration: 0.35)
  public static func timingCurve(_ p1x: Double, _ p1y: Double, _ p2x: Double, _ p2y: Double, duration: TimeInterval = 0.35) -> Animation {
    timingCurve(.bezier(startControlPoint: UnitPoint(x: p1x, y: p1y), endControlPoint: UnitPoint(x: p2x, y: p2y)), duration: duration)
  }
  public static func timingCurve(_ curve: UnitCurve, duration: TimeInterval) -> Animation { Animation(_ApxCurve(curve: curve, duration: duration)) }

  public static func spring(response: Double = 0.5, dampingFraction: Double = 0.825, blendDuration: TimeInterval = 0) -> Animation {
    Animation(_ApxSpring(spring: Spring(response: response, dampingRatio: dampingFraction), blend: blendDuration))
  }
  @_disfavoredOverload public static func spring(duration: TimeInterval = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation {
    Animation(_ApxSpring(spring: Spring(duration: duration, bounce: bounce), blend: blendDuration))
  }
  @_disfavoredOverload public static func spring(_ spring: Spring, blendDuration: TimeInterval = 0) -> Animation { Animation(_ApxSpring(spring: spring, blend: blendDuration)) }
  public static var spring: Animation { spring(duration: 0.5, bounce: 0) }
  public static func interactiveSpring(response: Double = 0.15, dampingFraction: Double = 0.86, blendDuration: TimeInterval = 0.25) -> Animation {
    spring(response: response, dampingFraction: dampingFraction, blendDuration: blendDuration)
  }
  @_disfavoredOverload public static func interactiveSpring(duration: TimeInterval = 0.15, extraBounce: Double = 0, blendDuration: TimeInterval = 0.25) -> Animation {
    spring(duration: duration, bounce: 0.14 + extraBounce, blendDuration: blendDuration)          // the damping fraction of the other form
  }
  public static var interactiveSpring: Animation { interactiveSpring(response: 0.15) }
  public static func smooth(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { spring(.smooth(duration: duration, extraBounce: extraBounce)) }
  public static var smooth: Animation { smooth() }
  public static func snappy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { spring(.snappy(duration: duration, extraBounce: extraBounce)) }
  public static var snappy: Animation { snappy() }
  public static func bouncy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { spring(.bouncy(duration: duration, extraBounce: extraBounce)) }
  public static var bouncy: Animation { bouncy() }
  /// Such a spring does not merge with the one before: both go on, and what they do adds up.
  public static func interpolatingSpring(mass: Double = 1.0, stiffness: Double, damping: Double, initialVelocity: Double = 0.0) -> Animation {
    interpolatingSpring(Spring(mass: mass, stiffness: stiffness, damping: damping, allowOverDamping: true), initialVelocity: initialVelocity)
  }
  public static func interpolatingSpring(duration: TimeInterval = 0.5, bounce: Double = 0, initialVelocity: Double = 0.0) -> Animation {
    interpolatingSpring(Spring(duration: duration, bounce: bounce), initialVelocity: initialVelocity)
  }
  public static func interpolatingSpring(_ spring: Spring, initialVelocity: Double = 0.0) -> Animation { Animation(_ApxSpring(spring: spring, start: initialVelocity, merges: false)) }
  public static var interpolatingSpring: Animation { interpolatingSpring(duration: 0.5) }

  public func delay(_ delay: TimeInterval) -> Animation { Animation(_ApxDelayed(base: _ApxHashed(self), by: delay)) }
  public func speed(_ speed: Double) -> Animation { Animation(_ApxFaster(base: _ApxHashed(self), speed: speed)) }
  public func repeatCount(_ repeatCount: Int, autoreverses: Bool = true) -> Animation { Animation(_ApxRepeated(base: _ApxHashed(self), count: repeatCount, turns: autoreverses)) }
  public func repeatForever(autoreverses: Bool = true) -> Animation { Animation(_ApxRepeated(base: _ApxHashed(self), count: nil, turns: autoreverses)) }
  /// Never over by itself: `settle` does not wait for it, and a new animation of the value takes its place.
  var isEndless: Bool { (box.base as? any _ApxLasting)?.isEndless ?? false }
}
extension Animation: Hashable { public func hash(into h: inout Hasher) { h.combine(AnyHashable(box.base)) } }
extension Animation: CustomStringConvertible, CustomDebugStringConvertible {
  public var description: String { "\(box.base)" }
  public var debugDescription: String { "Animation(\(box.base))" }
}

/// Ours say how long one run of them is, which a repetition asks.
protocol _ApxLasting: CustomAnimation { var lasts: Double { get }; var isEndless: Bool { get } }
extension _ApxLasting { var isEndless: Bool { false } }
struct _ApxHashed: Hashable {
  let a: Animation
  init(_ v: Animation) { a = v }
  var lasts: Double? { (a.box.base as? any _ApxLasting)?.lasts }
}

struct _ApxCurve: _ApxLasting {
  var curve: UnitCurve, duration: Double
  var lasts: Double { duration }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
    time >= duration ? nil : value.scaled(by: curve.value(at: time / duration))
  }
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? {
    time >= duration ? .zero : value.scaled(by: curve.velocity(at: time / duration) / duration)
  }
}
/// The velocity that a spring starts with, from the one that it goes on for.
enum _ApxStartVelocity<V: VectorArithmetic>: AnimationStateKey { static var defaultValue: V { .zero } }
struct _ApxSpring: _ApxLasting {
  var spring: Spring, blend = 0.0, start = 0.0, merges = true
  /// UNDOCUMENTED: a spring counts as done after its duration, as the documentation of the completion criteria says, and leaves
  /// when less than a thousandth is left.
  var lasts: Double { spring.settles(0.001) }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
    if time >= spring.duration { context.isLogicallyComplete = true }
    if time >= lasts { return nil }
    let v = context.state[_ApxStartVelocity<V>.self] + value.scaled(by: start)
    return spring.value(target: value, initialVelocity: v, time: time)
  }
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? {
    spring.velocity(target: value, initialVelocity: context.state[_ApxStartVelocity<V>.self] + value.scaled(by: start), time: time)
  }
  func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool {
    guard merges, let p = previous.base as? _ApxSpring, p.merges else { return false }
    context.state[_ApxStartVelocity<V>.self] = p.velocity(value: value, time: time, context: context) ?? .zero
    return true
  }
}
struct _ApxDelayed: _ApxLasting {
  var base: _ApxHashed, by: Double
  var lasts: Double { (base.lasts ?? .infinity) + by }
  var isEndless: Bool { base.a.isEndless }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { time < by ? .zero : base.a.animate(value: value, time: time - by, context: &context) }
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { time < by ? .zero : base.a.velocity(value: value, time: time - by, context: context) }
}
struct _ApxFaster: _ApxLasting {
  var base: _ApxHashed, speed: Double
  var lasts: Double { (base.lasts ?? .infinity) / speed }
  var isEndless: Bool { speed <= 0 || base.a.isEndless }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { base.a.animate(value: value, time: time * speed, context: &context) }
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { base.a.velocity(value: value, time: time * speed, context: context)?.scaled(by: speed) }
}
/// When the current one of the repetitions of an animation whose length nobody knows began, and which one it is.
enum _ApxRepeatState<V: VectorArithmetic>: AnimationStateKey { static var defaultValue: (began: Double, number: Int, inner: AnimationState<V>) { (0, 0, .init()) } }
/// UNDOCUMENTED: with an even count and a way back the last of them ends where it began, and the value then is the new one at once.
struct _ApxRepeated: _ApxLasting {
  var base: _ApxHashed, count: Int?, turns: Bool
  var lasts: Double { count.map { Double($0) * (base.lasts ?? .infinity) } ?? .infinity }
  var isEndless: Bool { count == nil || base.a.isEndless }
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
    var s = context.state[_ApxRepeatState<V>.self]
    if let l = base.lasts, l.isFinite {
      if l <= 0 { return nil }
      let n = Int(time / l); if n != s.number { s = (Double(n) * l, n, .init()) }
    }
    while count.map({ s.number < $0 }) ?? true {
      var c = context.withState(s.inner)
      if let v = base.a.animate(value: value, time: time - s.began, context: &c) {
        s.inner = c.state; context.state[_ApxRepeatState<V>.self] = s
        return turns && s.number % 2 == 1 ? value - v : v
      }
      if base.lasts != nil || time <= s.began { return turns && s.number % 2 == 1 ? .zero : value }     // the last moment of this one
      s = (time, s.number + 1, .init())
    }
    return nil
  }
  func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? {
    let s = context.state[_ApxRepeatState<V>.self], v = base.a.velocity(value: value, time: time - s.began, context: context.withState(s.inner))
    return turns && s.number % 2 == 1 ? v?.scaled(by: -1) : v
  }
}

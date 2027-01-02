// Springs and curves as the documentation of `Spring` and `UnitCurve` defines them: the movement of a mass on a damped spring, worked out in
// closed form, and Bezier curves through (0, 0) and (1, 1).
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct Spring: Hashable, Sendable {
  let omega: Double, zeta: Double, m: Double                // the angular frequency without damping, the damping ratio, the mass
  init(omega: Double, zeta: Double, mass: Double = 1) { self.omega = omega; self.zeta = max(0, zeta); m = mass }

  /// `bounce`: 0 is the spring that just does not overshoot, 1 one that never stops, below 0 one that is slower than needed.
  public init(duration: TimeInterval = 0.5, bounce: Double = 0) { self.init(response: duration, dampingRatio: bounce < 0 ? 1 / max(1 + bounce, 0.001) : 1 - bounce) }
  public init(response: Double, dampingRatio: Double) { self.init(omega: 2 * .pi / max(response, 0.001), zeta: dampingRatio) }
  public init(mass: Double = 1, stiffness: Double, damping: Double, allowOverDamping: Bool = false) {
    let z = damping / (2 * (stiffness * mass).squareRoot())
    self.init(omega: (stiffness / mass).squareRoot(), zeta: allowOverDamping ? z : min(z, 1), mass: mass)
  }
  public init(settlingDuration: TimeInterval, dampingRatio: Double, epsilon: Double = 0.001) {
    let one = Spring(omega: 1, zeta: dampingRatio)
    self.init(omega: one.settles(epsilon) / max(settlingDuration, 0.001), zeta: dampingRatio)
  }
  public static var smooth: Spring { smooth() }
  public static func smooth(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: extraBounce) }
  public static var snappy: Spring { snappy() }
  public static func snappy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: 0.15 + extraBounce) }
  public static var bouncy: Spring { bouncy() }
  public static func bouncy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: 0.3 + extraBounce) }

  public var duration: TimeInterval { response }
  public var bounce: Double { zeta > 1 ? 1 / zeta - 1 : 1 - zeta }
  public var response: Double { 2 * .pi / omega }
  public var dampingRatio: Double { zeta }
  public var mass: Double { m }
  public var stiffness: Double { omega * omega * m }
  public var damping: Double { 2 * zeta * omega * m }
  public var settlingDuration: TimeInterval { settles(0.001) }

  /// How much of a displacement and of a velocity at time 0 is left at `t`, and how fast those two change.
  func left(_ t: Double) -> (Double, Double, Double, Double) {
    if abs(zeta - 1) < 1e-6 {
      let e = exp(-omega * t)
      return ((1 + omega * t) * e, t * e, -omega * omega * t * e, (1 - omega * t) * e)
    }
    if zeta < 1 {
      let d = omega * (1 - zeta * zeta).squareRoot(), e = exp(-zeta * omega * t), s = sin(d * t), c = cos(d * t), k = zeta * omega / d
      return (e * (c + k * s), e * s / d, -omega * omega / d * e * s, e * (c - k * s))
    }
    let r = omega * (zeta * zeta - 1).squareRoot(), a = -zeta * omega + r, b = -zeta * omega - r, x = exp(a * t), y = exp(b * t)
    return ((a * y - b * x) / (a - b), (x - y) / (a - b), a * b * (y - x) / (a - b), (a * x - b * y) / (a - b))
  }
  /// The time after which less than `e` of a displacement is left for good.
  func settles(_ e: Double) -> Double {
    if zeta < 1e-4 { return .infinity }
    if zeta < 1 - 1e-6 { return -log(e * (1 - zeta * zeta).squareRoot()) / (zeta * omega) }
    var low = 0.0, high = 1 / omega
    while left(high).0 > e { low = high; high *= 2 }
    for _ in 0 ..< 40 { let mid = (low + high) / 2; if left(mid).0 > e { low = mid } else { high = mid } }
    return high
  }
  public func settlingDuration<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, epsilon: Double) -> TimeInterval {
    let size = target.magnitudeSquared.squareRoot() + initialVelocity.magnitudeSquared.squareRoot() / omega
    return size <= epsilon ? 0 : settles(min(0.5, epsilon / size))
  }
  public func value<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: TimeInterval) -> V {
    let k = left(max(0, time))
    return target.scaled(by: 1 - k.0) + initialVelocity.scaled(by: k.1)
  }
  public func velocity<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: TimeInterval) -> V {
    let k = left(max(0, time))
    return target.scaled(by: -k.2) + initialVelocity.scaled(by: k.3)
  }
  public func update<V: VectorArithmetic>(value: inout V, velocity: inout V, target: V, deltaTime: TimeInterval) {
    let k = left(max(0, deltaTime)), d = value - target, v = velocity
    value = target + d.scaled(by: k.0) + v.scaled(by: k.1)
    velocity = d.scaled(by: k.2) + v.scaled(by: k.3)
  }
  public func force<V: VectorArithmetic>(target: V, position: V, velocity: V) -> V { (target - position).scaled(by: stiffness) - velocity.scaled(by: damping) }

  public func value<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
    var r = toValue
    r.animatableData = fromValue.animatableData + value(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, time: time)
    return r
  }
  public func velocity<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
    var r = toValue
    r.animatableData = velocity(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, time: time)
    return r
  }
  public func settlingDuration<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, epsilon: Double) -> TimeInterval {
    settlingDuration(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, epsilon: epsilon)
  }
  public func force<V: Animatable>(fromValue: V, toValue: V, position: V, velocity: V) -> V {
    var r = toValue
    r.animatableData = force(target: toValue.animatableData, position: position.animatableData, velocity: velocity.animatableData)
    return r
  }
}

public struct UnitCurve: Hashable, Sendable {
  enum Kind: Hashable, Sendable { case bezier(Double, Double, Double, Double), circularIn, circularOut, circularInOut, circularOutIn }
  let kind: Kind
  init(_ k: Kind) { kind = k }
  public static func bezier(startControlPoint a: UnitPoint, endControlPoint b: UnitPoint) -> UnitCurve { UnitCurve(.bezier(a.x, a.y, b.x, b.y)) }
  public static let linear = UnitCurve(.bezier(0, 0, 1, 1))
  public static let easeIn = UnitCurve(.bezier(0.42, 0, 1, 1))
  public static let easeOut = UnitCurve(.bezier(0, 0, 0.58, 1))
  public static let easeInOut = UnitCurve(.bezier(0.42, 0, 0.58, 1))
  public static let easeInEaseOut = easeInOut
  public static let circularEaseIn = UnitCurve(.circularIn)
  public static let circularEaseOut = UnitCurve(.circularOut)
  public static let circularEaseInOut = UnitCurve(.circularInOut)

  private static func at(_ a: Double, _ b: Double, _ t: Double) -> Double { let u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t }
  private static func slope(_ a: Double, _ b: Double, _ t: Double) -> Double { let u = 1 - t; return 3 * u * u * a + 6 * u * t * (b - a) + 3 * t * t * (1 - b) }
  /// The place on the curve where it is `x` far across; the documentation has control points across held within 0 and 1.
  private static func place(_ a: Double, _ b: Double, _ x: Double) -> Double {
    var low = 0.0, high = 1.0, t = x
    for _ in 0 ..< 40 {
      let d = at(a, b, t) - x
      if abs(d) < 1e-9 { break }
      if d > 0 { high = t } else { low = t }
      let s = slope(a, b, t), next = s > 1e-6 ? t - d / s : -1
      t = next > low && next < high ? next : (low + high) / 2
    }
    return t
  }
  /// A half circle's quarter from (0, 0) to (1, 1).
  private static func circle(_ x: Double) -> Double { 1 - max(0, 1 - x * x).squareRoot() }
  public func value(at progress: Double) -> Double {
    let x = min(1, max(0, progress))
    switch kind {
    case .bezier(let ax, let ay, let bx, let by):
      if ax == ay && bx == by { return x }
      if x == 0 || x == 1 { return x }
      return Self.at(ay, by, Self.place(min(1, max(0, ax)), min(1, max(0, bx)), x))
    case .circularIn: return Self.circle(x)
    case .circularOut: return 1 - Self.circle(1 - x)
    case .circularInOut: return x < 0.5 ? Self.circle(2 * x) / 2 : 1 - Self.circle(2 - 2 * x) / 2
    case .circularOutIn: return x < 0.5 ? (1 - Self.circle(1 - 2 * x)) / 2 : (1 + Self.circle(2 * x - 1)) / 2
    }
  }
  public func velocity(at progress: Double) -> Double {
    let x = min(1, max(0, progress))
    if case .bezier(let ax, let ay, let bx, let by) = kind {
      if ax == ay && bx == by { return 1 }
      let cx = min(1, max(0, ax)), dx = min(1, max(0, bx)), t = min(1 - 1e-6, max(1e-6, Self.place(cx, dx, x)))
      return Self.slope(ay, by, t) / max(Self.slope(cx, dx, t), 1e-9)
    }
    let h = 1e-5, a = max(0, x - h), b = min(1, x + h)
    return (value(at: b) - value(at: a)) / (b - a)
  }
  public var inverse: UnitCurve {
    switch kind {
    case .bezier(let ax, let ay, let bx, let by): return UnitCurve(.bezier(ay, ax, by, bx))
    case .circularIn: return UnitCurve(.circularOut)
    case .circularOut: return UnitCurve(.circularIn)
    case .circularInOut: return UnitCurve(.circularOutIn)
    case .circularOutIn: return UnitCurve(.circularInOut)
    }
  }
}

// Gestures as values, and what recognises them. DESIGN.md, 4.
//
// Each gesture makes a machine, which lives as long as the view that has the gesture and is fed all changes of the fingers on it. A machine
// knows nothing of the kit or of other gestures; Motion/Recognizer.swift runs one within a recognizer of the kit, which arbitrates.
#if canImport(UIKit)
import CoreGraphics
import Foundation

@MainActor @preconcurrency public protocol Gesture<Value> {
  associatedtype Value
  associatedtype Body: Gesture
  nonisolated static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value>
  var body: Body { get }
#if !APX_CLIENT
  /// Makes a machine, or gives `old` the new value of the gesture. `at`: where the gesture's own properties have their slots in `n`.
  nonisolated static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value>
#endif
}
public struct _GestureInputs { var a = 0 }
public struct _GestureOutputs<Value> { var a = 0 }
extension Gesture {
  nonisolated public static func _makeGesture(gesture: _GraphValue<Self>, inputs: _GestureInputs) -> _GestureOutputs<Value> { _apxNotRun("_makeGesture") }
  /// One of the app's own: what its body is.
  nonisolated public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    if Body.self == Never.self { _apxGap("the gesture \(Self.self)"); return _ApxMachine() }
    var g = g
    _apxAttachProperties(of: &g, n, at)
    let v = g
    let m = MainActor.assumeIsolated { Body._apxGesture(v.body, old, n, at + 4096) }
    return unsafeDowncast(m as AnyObject, to: _ApxMachine<Value>.self)
  }
}
extension Gesture where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Never: Gesture {}

// MARK: Machines

public struct _ApxFinger { var id: ObjectIdentifier, down: CGPoint, at: CGPoint, isNew = false, isUp = false }
/// A change of the fingers, or only of the time. Points are the window's.
public final class _ApxFingers {
  let all: [_ApxFinger], time: Double
  /// A point of the window in another space.
  let place: (CGPoint, CoordinateSpace) -> CGPoint
  init(_ a: [_ApxFinger], _ t: Double, _ p: @escaping (CGPoint, CoordinateSpace) -> CGPoint) { all = a; time = t; place = p }
  var down: [_ApxFinger] { all.filter { !$0.isUp } }
}
public enum _ApxStage { case possible, active, ended, failed }
public class _ApxMachine<Value> {
  var stage = _ApxStage.possible, value: Value?
  /// Counts the values.
  var count = 0
  /// It tells what it sees, but does not claim the touches yet: a long press that is not long enough.
  var isTentative: Bool { false }
  /// When it wants to be fed without a change of the fingers.
  var due: Double? { nil }
  /// How many taps, if that is what it is.
  var taps: Int { 0 }
  /// What it has recognized is a movement, as scrolling is one.
  var isByMovement: Bool { false }
  func feed(_ f: _ApxFingers) {}
  /// Back to the start: after an end, or because others took the touches.
  func reset() { stage = .possible; value = nil }
  /// What the app is told, in order; the owner says when.
  var say: ((_ isTentative: Bool, @escaping () -> Void) -> Void)?
  func link(_ f: @escaping (Bool, @escaping () -> Void) -> Void) { say = f }
  final func set(_ v: Value, _ s: _ApxStage) { value = v; stage = s; count += 1 }
  final func fail() { if stage != .ended { stage = .failed } }
  final var isDone: Bool { stage == .ended || stage == .failed }
}

/// UNDOCUMENTED: a tap may move by 45 points and take 0.75 s, and the next one comes within 0.35 s, as with the runner's own recognizer.
final class _ApxTaps<V>: _ApxMachine<V> {
  var wanted = 1, make: (_ApxFingers, CGPoint) -> V
  private var done = 0, until: Double?, first = CGPoint.zero
  init(_ f: @escaping (_ApxFingers, CGPoint) -> V) { make = f }
  override var due: Double? { isDone ? nil : until }
  override var taps: Int { wanted }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    if let until, f.time >= until { fail(); return }
    if f.down.count > 1 { fail(); return }
    guard let t = f.all.first else { return }
    if t.isNew {
      if done > 0 && _apxFar(t.at, first) > 45 { fail(); return }
      if done == 0 { first = t.at }
      until = f.time + 0.75
    }
    if _apxFar(t.at, t.down) > 45 { fail(); return }
    if t.isUp {
      done += 1
      if done >= wanted { until = nil; set(make(f, t.at), .ended) } else { until = f.time + 0.35 }
    }
  }
  override func reset() { super.reset(); done = 0; until = nil }
}
func _apxFar(_ a: CGPoint, _ b: CGPoint) -> CGFloat { let x = a.x - b.x, y = a.y - b.y; return (x * x + y * y).squareRoot() }

final class _ApxLongPress: _ApxMachine<Bool> {
  var g = LongPressGesture()
  private var until: Double?
  override var isTentative: Bool { stage == .active }
  override var due: Double? { stage == .active ? until : nil }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    if f.down.count > 1 || f.all.contains(where: { _apxFar($0.at, $0.down) > g.maximumDistance }) { fail(); return }
    if until == nil, !f.down.isEmpty { until = f.time + g.minimumDuration; set(true, .active) }
    if let until, f.time >= until { set(true, .ended) } else if until != nil && f.down.isEmpty { fail() }
  }
  override func reset() { super.reset(); until = nil }
}
/// The last tenth of a second of something that moves.
struct _ApxTrace {
  private var seen: [(at: Double, v: CGPoint)] = []
  mutating func add(_ v: CGPoint, _ t: Double) { seen.append((t, v)); seen.removeAll { t - $0.at > 0.12 } }
  func velocity(_ now: Double) -> CGSize {
    guard let a = seen.first, let b = seen.last, now - b.at <= 0.1, b.at - a.at > 0.001 else { return .zero }
    let d = CGFloat(b.at - a.at)
    return CGSize(width: (b.v.x - a.v.x) / d, height: (b.v.y - a.v.y) / d)
  }
}
final class _ApxDrag: _ApxMachine<DragGesture.Value> {
  var g = DragGesture()
  private var trace = _ApxTrace(), finger: ObjectIdentifier?, start = CGPoint.zero
  override var isByMovement: Bool { true }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    if finger == nil, let t = f.down.first { finger = t.id; start = t.down; trace.add(t.down, f.time) }
    guard let t = f.all.first(where: { $0.id == finger }) else { return }
    trace.add(t.at, f.time)
    if stage == .possible && _apxFar(t.at, start) < g.minimumDistance { if t.isUp { fail() }; return }
    let a = f.place(start, g.coordinateSpace), b = f.place(t.at, g.coordinateSpace)
    set(.init(time: Date(), location: b, startLocation: a, velocity: trace.velocity(f.time)), t.isUp ? .ended : .active)
  }
  override func reset() { super.reset(); trace = _ApxTrace(); finger = nil }
}
/// Two fingers: how far apart they are and at which angle.
final class _ApxPair<V>: _ApxMachine<V> {
  /// The scale, the angle turned, their changes in a second, and the middle in the window at the start.
  typealias Now = (scale: CGFloat, angle: Double, scaleSpeed: CGFloat, angleSpeed: Double, middle: CGPoint)
  var starts: (Now) -> Bool, make: (_ApxFingers, Now) -> V
  private var first: (CGFloat, CGPoint)?, last = 0.0, turned = 0.0, trace = _ApxTrace()
  init(_ s: @escaping (Now) -> Bool, _ m: @escaping (_ApxFingers, Now) -> V) { starts = s; make = m }
  override var isByMovement: Bool { true }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    guard f.all.count >= 2 else {
      if stage == .active { stage = .ended; count += 1 } else if f.down.isEmpty { fail() }
      return
    }
    let a = f.all[0].at, b = f.all[1].at, apart = max(1, _apxFar(a, b)), angle = atan2(Double(b.y - a.y), Double(b.x - a.x))
    if first == nil { first = (apart, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)); last = angle }
    var d = angle - last
    if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
    turned += d; last = angle
    let scale = apart / first!.0
    trace.add(CGPoint(x: scale, y: CGFloat(turned)), f.time)
    let speed = trace.velocity(f.time), now: Now = (scale, turned, speed.width, Double(speed.height), first!.1)
    if stage == .possible && !starts(now) { if f.down.isEmpty { fail() }; return }
    set(make(f, now), f.down.count < 2 ? .ended : .active)
  }
  override func reset() { super.reset(); first = nil; turned = 0; trace = _ApxTrace() }
}

/// What has one gesture in it and gives on its value.
class _ApxAround<A, V>: _ApxMachine<V> {
  let base: _ApxMachine<A>
  private var told = 0
  init(_ b: _ApxMachine<A>) { base = b }
  override var isTentative: Bool { base.isTentative }
  override var due: Double? { base.due }
  override var taps: Int { base.taps }
  override var isByMovement: Bool { base.isByMovement }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    base.feed(f)
    if base.count != told, let v = base.value { told = base.count; let n = turn(v); if base.stage == .ended { set(n, .ended) } else { set(n, .active) } }
    if base.stage == .failed { fail() }
  }
  func turn(_ v: A) -> V { fatalError() }
  override func reset() { super.reset(); base.reset() }
  override func link(_ f: @escaping (Bool, @escaping () -> Void) -> Void) { super.link(f); base.link(f) }
}
final class _ApxMapped<A, V>: _ApxAround<A, V> {
  var map: (A) -> V
  init(_ b: _ApxMachine<A>, _ m: @escaping (A) -> V) { map = m; super.init(b) }
  override func turn(_ v: A) -> V { map(v) }
}
final class _ApxTold<V>: _ApxAround<V, V> {
  /// With the value, and whether it is the last.
  var action: (V) -> Void, atEnd: Bool, same: ((V, V) -> Bool)?
  private var last: V?
  init(_ b: _ApxMachine<V>, atEnd e: Bool, same s: ((V, V) -> Bool)? = nil, _ a: @escaping (V) -> Void) { action = a; atEnd = e; same = s; super.init(b) }
  override func turn(_ v: V) -> V {
    let ends = base.stage == .ended
    if atEnd ? ends : !(last.map { l in same?(l, v) ?? false } ?? false) {
      let a = action
      say?(isTentative) { a(v) }
    }
    last = v; return v
  }
  override func reset() { super.reset(); last = nil }
}
final class _ApxStateMachine<V, S>: _ApxAround<V, V> {
  var state: GestureState<S>, change: (V, inout S, inout Transaction) -> Void
  private var isSet = false
  init(_ b: _ApxMachine<V>, _ s: GestureState<S>, _ c: @escaping (V, inout S, inout Transaction) -> Void) { state = s; change = c; super.init(b) }
  override func turn(_ v: V) -> V {
    if base.stage == .ended { return v }
    say?(isTentative) { [weak self] in
      guard let self else { return }
      var t = Transaction(), now = self.state.wrappedValue
      self.isSet = true
      self.change(v, &now, &t)
      self.state._state._location?.set(now, t)
    }
    return v
  }
  /// Ended, failed or cancelled: the state is what it was at first.
  override func reset() {
    super.reset()
    if !isSet { return }
    isSet = false
    var t = Transaction()
    state._reset(state.wrappedValue, &t)
    state._state._location?.set(state._state._value, t)
  }
}

final class _ApxSequenced<A, B>: _ApxMachine<SequenceGesture<A, B>.Value> where A: Gesture, B: Gesture {
  let a: _ApxMachine<A.Value>, b: _ApxMachine<B.Value>
  private var told = 0
  init(_ x: _ApxMachine<A.Value>, _ y: _ApxMachine<B.Value>) { a = x; b = y }
  override var isTentative: Bool { a.stage != .ended && a.isTentative }
  /// A press that was long enough has the finger for the movement that follows.
  override var isByMovement: Bool { a.taps > 0 ? b.isByMovement : a.isByMovement }
  override var due: Double? { a.stage == .ended ? b.due : a.due }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    if a.stage != .ended {
      a.feed(f)
      if a.stage == .failed { fail(); return }
      if a.count != told, let v = a.value { told = a.count; set(a.stage == .ended ? .second(v, nil) : .first(v), .active) }
      guard a.stage == .ended else { return }
      // The fingers that are still down are new to the second one.
      b.feed(_ApxFingers(f.down.map { var t = $0; t.isNew = true; t.down = t.at; return t }, f.time, f.place))
    } else { b.feed(f) }
    if b.stage == .failed { fail() } else if let v = b.value, let first = a.value { set(.second(first, v), b.stage == .ended ? .ended : .active) }
  }
  override func reset() { super.reset(); a.reset(); b.reset() }
  override func link(_ f: @escaping (Bool, @escaping () -> Void) -> Void) { super.link(f); a.link(f); b.link(f) }
}
final class _ApxTogether<A, B>: _ApxMachine<SimultaneousGesture<A, B>.Value> where A: Gesture, B: Gesture {
  let a: _ApxMachine<A.Value>, b: _ApxMachine<B.Value>
  init(_ x: _ApxMachine<A.Value>, _ y: _ApxMachine<B.Value>) { a = x; b = y }
  private func firm<T>(_ m: _ApxMachine<T>) -> Bool { m.stage == .ended || (m.stage == .active && !m.isTentative) }
  override var isTentative: Bool { !firm(a) && !firm(b) }
  override var isByMovement: Bool { (firm(a) || firm(b)) && (!firm(a) || a.isByMovement) && (!firm(b) || b.isByMovement) }
  override var due: Double? { [a.due, b.due].compactMap { $0 }.min() }
  override var taps: Int { max(a.taps, b.taps) }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    let was = (a.count, b.count)
    a.feed(f); b.feed(f)
    if a.stage == .failed && b.stage == .failed { fail(); return }
    if was != (a.count, b.count) || (a.isDone && b.isDone) {
      set(.init(first: a.stage == .failed ? nil : a.value, second: b.stage == .failed ? nil : b.value), a.isDone && b.isDone ? .ended : .active)
    }
  }
  override func reset() { super.reset(); a.reset(); b.reset() }
  override func link(_ f: @escaping (Bool, @escaping () -> Void) -> Void) { super.link(f); a.link(f); b.link(f) }
}
final class _ApxEither<A, B>: _ApxMachine<ExclusiveGesture<A, B>.Value> where A: Gesture, B: Gesture {
  let a: _ApxMachine<A.Value>, b: _ApxMachine<B.Value>
  /// What the second one says is not told before the first has failed.
  private var held: [(Bool, () -> Void)] = [], told = 0
  init(_ x: _ApxMachine<A.Value>, _ y: _ApxMachine<B.Value>) { a = x; b = y }
  /// Also once the first has failed while the second has not decided: what the first said claims nothing for that one.
  override var isTentative: Bool { a.stage == .failed ? b.stage == .possible || b.isTentative : a.isTentative }
  override var isByMovement: Bool { a.stage == .failed ? b.isByMovement : a.isByMovement }
  override var due: Double? { [a.due, b.due].compactMap { $0 }.min() }
  override var taps: Int { max(a.taps, b.taps) }
  override func feed(_ f: _ApxFingers) {
    if isDone { return }
    let was = a.count
    a.feed(f)
    if a.count != was, let v = a.value { set(.first(v), a.stage == .ended ? .ended : .active) }
    if a.stage == .ended { b.reset(); held = []; return }
    if a.stage == .active && !a.isTentative { b.reset(); held = []; return }
    b.feed(f)
    guard a.stage == .failed else { return }
    for h in held { say?(h.0, h.1) }
    held = []
    if b.count != told, let v = b.value { told = b.count; set(.second(v), b.stage == .ended ? .ended : .active) }
    if b.stage == .failed { fail() }
  }
  override func reset() { super.reset(); a.reset(); b.reset(); held = [] }
  override func link(_ f: @escaping (Bool, @escaping () -> Void) -> Void) {
    super.link(f); a.link(f)
    b.link { [weak self] t, s in if let self { if self.a.stage == .failed { f(t, s) } else { self.held.append((t, s)) } } }
  }
}

// MARK: The gestures

public struct TapGesture: Gesture {
  public typealias Value = Void
  public typealias Body = Never
  public var count: Int
  public init(count: Int = 1) { self.count = count }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Void> { let m = old as? _ApxTaps<Void> ?? _ApxTaps { _, _ in }; m.wanted = g.count; return m }
}
public struct SpatialTapGesture: Gesture {
  public typealias Body = Never
  public struct Value: Equatable, @unchecked Sendable { public var location: CGPoint; public static func == (a: Value, b: Value) -> Bool { a.location.equalTo(b.location) } }
  public var count: Int
  public var coordinateSpace: CoordinateSpace
  @_disfavoredOverload public init(count: Int = 1, coordinateSpace: CoordinateSpace = .local) { self.count = count; self.coordinateSpace = coordinateSpace }
  public init(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local) { self.count = count; self.coordinateSpace = coordinateSpace.coordinateSpace }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let m = old as? _ApxTaps<Value> ?? _ApxTaps { _, p in Value(location: p) }
    m.wanted = g.count; m.make = { f, p in Value(location: f.place(p, g.coordinateSpace)) }; return m
  }
}
public struct LongPressGesture: Gesture {
  public typealias Value = Bool
  public typealias Body = Never
  public var minimumDuration: Double
  public var maximumDistance: CGFloat
  public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) { self.minimumDuration = minimumDuration; self.maximumDistance = maximumDistance }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Bool> { let m = old as? _ApxLongPress ?? _ApxLongPress(); m.g = g; return m }
}
public struct DragGesture: Gesture {
  public typealias Body = Never
  public struct Value: Equatable, @unchecked Sendable {
    public var time: Date
    public var location: CGPoint
    public var startLocation: CGPoint
    public internal(set) var velocity: CGSize
    public var translation: CGSize { CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y) }
    /// UNDOCUMENTED: as far as it goes in a quarter of a second at its velocity.
    public var predictedEndLocation: CGPoint { CGPoint(x: location.x + velocity.width / 4, y: location.y + velocity.height / 4) }
    public var predictedEndTranslation: CGSize { CGSize(width: predictedEndLocation.x - startLocation.x, height: predictedEndLocation.y - startLocation.y) }
    public static func == (a: Value, b: Value) -> Bool { a.time == b.time && a.location.equalTo(b.location) && a.startLocation.equalTo(b.startLocation) && a.velocity.equalTo(b.velocity) }
  }
  public var minimumDistance: CGFloat
  public var coordinateSpace: CoordinateSpace
  @_disfavoredOverload public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) { self.minimumDistance = minimumDistance; self.coordinateSpace = coordinateSpace }
  public init(minimumDistance: CGFloat = 10, coordinateSpace: some CoordinateSpaceProtocol = .local) { self.minimumDistance = minimumDistance; self.coordinateSpace = coordinateSpace.coordinateSpace }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> { let m = old as? _ApxDrag ?? _ApxDrag(); m.g = g; return m }
}
extension _ApxPair {
  static func scaled(_ least: CGFloat) -> (Now) -> Bool { { abs($0.scale - 1) >= least } }
  static func turned(_ least: Angle) -> (Now) -> Bool { { abs($0.angle) >= least.radians } }
}
/// Where the fingers were at first, in the view, and which part of the view that is.
private func anchor(_ f: _ApxFingers, _ p: CGPoint, _ n: _ApxNode?) -> (CGPoint, UnitPoint) {
  let at = f.place(p, .local), z = (n?.view as? _ApxTouchView)?.bounds.size ?? .zero
  let part = UnitPoint(x: z.width > 0 ? at.x / z.width : 0, y: z.height > 0 ? at.y / z.height : 0)
  return (at, n?.context.environment.seen(part) ?? part)         // an app hands it on to scaleEffect as an anchor
}
public struct MagnificationGesture: Gesture {
  public typealias Value = CGFloat
  public typealias Body = Never
  public var minimumScaleDelta: CGFloat
  public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<CGFloat> {
    let m = old as? _ApxPair<CGFloat> ?? _ApxPair({ _ in false }, { _, p in p.scale })
    m.starts = _ApxPair<CGFloat>.scaled(g.minimumScaleDelta); return m
  }
}
public struct MagnifyGesture: Gesture {
  public typealias Body = Never
  public struct Value: Equatable, @unchecked Sendable {
    public var time: Date
    public var magnification: CGFloat
    public var velocity: CGFloat
    public var startAnchor: UnitPoint
    public var startLocation: CGPoint
    public static func == (a: Value, b: Value) -> Bool { a.time == b.time && a.magnification == b.magnification && a.velocity == b.velocity && a.startLocation.equalTo(b.startLocation) }
  }
  public var minimumScaleDelta: CGFloat
  public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let m = old as? _ApxPair<Value> ?? _ApxPair({ _ in false }, { [weak n] f, p in
      let a = anchor(f, p.middle, n); return Value(time: Date(), magnification: p.scale, velocity: p.scaleSpeed, startAnchor: a.1, startLocation: a.0)
    })
    m.starts = _ApxPair<Value>.scaled(g.minimumScaleDelta); return m
  }
}
public struct RotationGesture: Gesture {
  public typealias Value = Angle
  public typealias Body = Never
  public var minimumAngleDelta: Angle
  public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Angle> {
    let m = old as? _ApxPair<Angle> ?? _ApxPair({ _ in false }, { _, p in Angle(radians: p.angle) })
    m.starts = _ApxPair<Angle>.turned(g.minimumAngleDelta); return m
  }
}
public struct RotateGesture: Gesture {
  public typealias Body = Never
  public struct Value: Equatable, @unchecked Sendable {
    public var time: Date
    public var rotation: Angle
    public var velocity: Angle
    public var startAnchor: UnitPoint
    public var startLocation: CGPoint
    public static func == (a: Value, b: Value) -> Bool { a.time == b.time && a.rotation == b.rotation && a.velocity == b.velocity && a.startLocation.equalTo(b.startLocation) }
  }
  public var minimumAngleDelta: Angle
  public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let m = old as? _ApxPair<Value> ?? _ApxPair({ _ in false }, { [weak n] f, p in
      let a = anchor(f, p.middle, n); return Value(time: Date(), rotation: Angle(radians: p.angle), velocity: Angle(radians: p.angleSpeed), startAnchor: a.1, startLocation: a.0)
    })
    m.starts = _ApxPair<Value>.turned(g.minimumAngleDelta); return m
  }
}

@frozen public struct AnyGesture<Value>: Gesture {                               // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline final class Storage {
    let make: (AnyObject?, _ApxNode, Int) -> _ApxMachine<Value>, type: Any.Type
    init<T: Gesture>(_ g: T) where T.Value == Value { type = T.self; make = { T._apxGesture(g, $0, $1, $2) } }
  }
  @usableFromInline var storage: Storage
  public init<T: Gesture>(_ gesture: T) where Value == T.Value { storage = Storage(gesture) }
  private final class Machine: _ApxAround<Value, Value> { var type: Any.Type?; override func turn(_ v: Value) -> Value { v } }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = (old as? Machine).flatMap { $0.type == g.storage.type ? $0 : nil }, inside = g.storage.make(was?.base, n, at + 8)
    if let was, was.base === inside { return was }
    let m = Machine(inside); m.type = g.storage.type; return m
  }
}
extension Optional: Gesture where Wrapped: Gesture {
  public typealias Value = Wrapped.Value
  public typealias Body = Never
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Wrapped.Value> { g.map { Wrapped._apxGesture($0, old, n, at) } ?? _ApxNothing() }
}
final class _ApxNothing<V>: _ApxMachine<V> { override func feed(_ f: _ApxFingers) { fail() } }

public struct _EndedGesture<Content: Gesture>: Gesture {
  public typealias Value = Content.Value
  public typealias Body = Never
  var content: Content, action: (Value) -> Void
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxTold<Content.Value>, b = Content._apxGesture(g.content, was?.base, n, at + 8)
    if let was, was.base === b, was.atEnd { was.action = g.action; return was }
    return _ApxTold(b, atEnd: true, g.action)
  }
}
public struct _ChangedGesture<Content: Gesture>: Gesture where Content.Value: Equatable {
  public typealias Value = Content.Value
  public typealias Body = Never
  var content: Content, action: (Value) -> Void
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxTold<Content.Value>, b = Content._apxGesture(g.content, was?.base, n, at + 8)
    if let was, was.base === b, !was.atEnd { was.action = g.action; return was }
    return _ApxTold(b, atEnd: false, same: ==, g.action)
  }
}
public struct _MapGesture<Content: Gesture, Value>: Gesture {
  public typealias Body = Never
  var content: Content, map: (Content.Value) -> Value
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxMapped<Content.Value, Value>, b = Content._apxGesture(g.content, was?.base, n, at + 8)
    if let was, was.base === b { was.map = g.map; return was }
    return _ApxMapped(b, g.map)
  }
}
@frozen @propertyWrapper public struct GestureState<Value>: DynamicProperty {     // LAYOUT: probed
  @usableFromInline var _state: State<Value>
  @usableFromInline var _reset: (Value, inout Transaction) -> Void
  public var wrappedValue: Value { _state.wrappedValue }
  public var projectedValue: GestureState<Value> { self }
  public init(wrappedValue: Value) { self.init(wrappedValue: wrappedValue, reset: { _, _ in }) }
  public init(wrappedValue: Value, resetTransaction: Transaction) { self.init(wrappedValue: wrappedValue, reset: { _, t in t = resetTransaction }) }
  public init(wrappedValue: Value, reset: @escaping (Value, inout Transaction) -> Void) { _state = State(wrappedValue: wrappedValue); _reset = reset }
  public init(initialValue: Value) { self.init(wrappedValue: initialValue) }
  public init(initialValue: Value, resetTransaction: Transaction) { self.init(wrappedValue: initialValue, resetTransaction: resetTransaction) }
  public init(initialValue: Value, reset: @escaping (Value, inout Transaction) -> Void) { self.init(wrappedValue: initialValue, reset: reset) }
}
extension GestureState where Value: ExpressibleByNilLiteral {
  public init(resetTransaction: Transaction = Transaction()) { self.init(wrappedValue: nil, resetTransaction: resetTransaction) }
  public init(reset: @escaping (Value, inout Transaction) -> Void) { self.init(wrappedValue: nil, reset: reset) }
}
@frozen public struct GestureStateGesture<Base: Gesture, State>: Gesture {        // LAYOUT: probed
  public typealias Value = Base.Value
  public typealias Body = Never
  public var base: Base
  public var state: GestureState<State>
  public var body_: (Value, inout State, inout Transaction) -> Void
  @inlinable public init(base: Base, state: GestureState<State>, body: @escaping (Value, inout State, inout Transaction) -> Void) { self.base = base; self.state = state; self.body_ = body }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxStateMachine<Value, State>, b = Base._apxGesture(g.base, was?.base, n, at + 8)
    if let was, was.base === b { was.state = g.state; was.change = g.body_; return was }
    return _ApxStateMachine(b, g.state, g.body_)
  }
}
@frozen public struct SequenceGesture<First: Gesture, Second: Gesture>: Gesture { // LAYOUT: probed
  public typealias Body = Never
  @frozen public enum Value { case first(First.Value), second(First.Value, Second.Value?) }
  public var first: First
  public var second: Second
  @inlinable public init(_ first: First, _ second: Second) { self.first = first; self.second = second }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxSequenced<First, Second>, a = First._apxGesture(g.first, was?.a, n, at + 8), b = Second._apxGesture(g.second, was?.b, n, at + 1 << 20)
    if let was, was.a === a, was.b === b { return was }
    return _ApxSequenced(a, b)
  }
}
extension SequenceGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}
@frozen public struct SimultaneousGesture<First: Gesture, Second: Gesture>: Gesture { // LAYOUT: probed
  public typealias Body = Never
  @frozen public struct Value { public var first: First.Value?; public var second: Second.Value? }
  public var first: First
  public var second: Second
  @inlinable public init(_ first: First, _ second: Second) { self.first = first; self.second = second }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxTogether<First, Second>, a = First._apxGesture(g.first, was?.a, n, at + 8), b = Second._apxGesture(g.second, was?.b, n, at + 1 << 20)
    if let was, was.a === a, was.b === b { return was }
    return _ApxTogether(a, b)
  }
}
extension SimultaneousGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}
extension SimultaneousGesture.Value: Hashable where First.Value: Hashable, Second.Value: Hashable {}
@frozen public struct ExclusiveGesture<First: Gesture, Second: Gesture>: Gesture { // LAYOUT: probed
  public typealias Body = Never
  @frozen public enum Value { case first(First.Value), second(Second.Value) }
  public var first: First
  public var second: Second
  @inlinable public init(_ first: First, _ second: Second) { self.first = first; self.second = second }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<Value> {
    let was = old as? _ApxEither<First, Second>, a = First._apxGesture(g.first, was?.a, n, at + 8), b = Second._apxGesture(g.second, was?.b, n, at + 1 << 20)
    if let was, was.a === a, was.b === b { return was }
    return _ApxEither(a, b)
  }
}
extension ExclusiveGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}

extension Gesture {
  nonisolated public func onEnded(_ action: @escaping (Value) -> Void) -> _EndedGesture<Self> { _EndedGesture(content: self, action: action) }
  @inlinable nonisolated public func updating<S>(_ state: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> GestureStateGesture<Self, S> { GestureStateGesture(base: self, state: state, body: body) }
  @inlinable nonisolated public func simultaneously<G: Gesture>(with other: G) -> SimultaneousGesture<Self, G> { SimultaneousGesture(self, other) }
  @inlinable nonisolated public func sequenced<G: Gesture>(before other: G) -> SequenceGesture<Self, G> { SequenceGesture(self, other) }
  @inlinable nonisolated public func exclusively<G: Gesture>(before other: G) -> ExclusiveGesture<Self, G> { ExclusiveGesture(self, other) }
  nonisolated public func map<T>(_ body: @escaping (Value) -> T) -> _MapGesture<Self, T> { _MapGesture(content: self, map: body) }
}
extension Gesture where Value: Equatable { nonisolated public func onChanged(_ action: @escaping (Value) -> Void) -> _ChangedGesture<Self> { _ChangedGesture(content: self, action: action) } }

@frozen public struct GestureMask: OptionSet, Sendable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let none: GestureMask = [], gesture = GestureMask(rawValue: 1), subviews = GestureMask(rawValue: 2), all: GestureMask = [.gesture, .subviews]
}
#endif

// Views that change by themselves: through phases, along keyframes, by the clock.
import Foundation

// MARK: Phases

public struct PhaseAnimator<Phase: Equatable, Content: View>: View {
  public typealias Body = Never
  let phases: [Phase], trigger: AnyHashableOrNot?, content: (Phase) -> Content, animation: (Phase) -> Animation?
  struct AnyHashableOrNot { let value: Any, same: (Any) -> Bool; init<T: Equatable>(_ v: T) { value = v; same = { ($0 as? T) == v } } }
  nonisolated public init(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (Phase) -> Content, animation: @escaping (Phase) -> Animation? = { _ in .default }) {
    self.phases = Array(phases); trigger = nil; self.content = content; self.animation = animation
  }
  nonisolated public init(_ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (Phase) -> Content, animation: @escaping (Phase) -> Animation? = { _ in .default }) {
    self.phases = Array(phases); self.trigger = AnyHashableOrNot(trigger); self.content = content; self.animation = animation
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    guard let n = old as? _ApxPhaseNode<Phase, Content> else { let n = _ApxPhaseNode(v, cx); n.update(); n.start(); return n }
    n.take(v, cx); return n
  }
}
/// Without a trigger round and round, with one once round for each change of it. The next phase begins when the animations to the one before
/// are logically complete.
final class _ApxPhaseNode<P: Equatable, C: View>: _ApxNode {
  private var value: PhaseAnimator<P, C>, at = 0, isRunning = false, again = false
  init(_ v: PhaseAnimator<P, C>, _ cx: _ApxContext) { value = v; super.init(cx) }
  func take(_ v: PhaseAnimator<P, C>, _ cx: _ApxContext) {
    let changed = v.trigger.map { t in value.trigger.map { !t.same($0.value) } ?? true } ?? false
    value = v; context = cx; isWaiting = false
    if at >= v.phases.count { at = 0 }
    update()
    if changed { if isRunning { again = true } else { start(true) } } else if v.trigger == nil && !isRunning { start() }
  }
  func start(_ triggered: Bool = false) {
    guard value.phases.count > 1, triggered || value.trigger == nil else { return }
    isRunning = true
    context.host.after(.appear) { [weak self] in self?.next() }
  }
  override func update() {
    guard !value.phases.isEmpty else { _apxGap("a PhaseAnimator without phases"); return }
    only(_apxTracking(self) { value.content(value.phases[at]) }, context)
  }
  private func next() {
    guard isAlive, value.phases.count > 1 else { isRunning = false; return }
    at = (at + 1) % value.phases.count
    let ends = value.trigger != nil
    let g = _ApxAnimationGroup(endless: !ends) { [weak self] in
      _ApxAnimator.shared.nextFrame(finite: ends) { _ in
        guard let self, self.isAlive else { return }
        if ends && self.at == 0 { if self.again { self.again = false } else { self.isRunning = false; return } }
        self.next()
      }
    }
    var t = Transaction(animation: value.animation(value.phases[at]))
    t.groups = [g]
    invalidate(t); g.close()
  }
}
extension View {
  nonisolated public func phaseAnimator<Phase: Equatable>(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View, animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View {
    PhaseAnimator(phases, content: { content(PlaceholderContentView(content: self), $0) }, animation: animation)
  }
  nonisolated public func phaseAnimator<Phase: Equatable>(_ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View, animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View {
    PhaseAnimator(phases, trigger: trigger, content: { content(PlaceholderContentView(content: self), $0) }, animation: animation)
  }
}

// MARK: Keyframes

/// One keyframe of a track as the evaluation wants it.
public struct _ApxKeyframe<V: Animatable> {
  enum Kind { case linear(UnitCurve), cubic(V?, V?), spring(Spring, V?), move }
  var kind: Kind, to: V, duration: Double
}
/// The value of a root along all its tracks: each writes its part.
public struct _ApxKeyframeTrack<Root> { var duration: Double, write: (inout Root, Double) -> Void }

public protocol KeyframeTrackContent<Value> {
  associatedtype Value: Animatable
  associatedtype Body: KeyframeTrackContent
  var body: Body { get }
#if !APX_CLIENT
  var _apxPartFrames: [_ApxKeyframe<Value>] { get }
#endif
}
extension KeyframeTrackContent {
  public var _apxPartFrames: [_ApxKeyframe<Value>] { (body._apxPartFrames as? [_ApxKeyframe<Value>]) ?? [] }
}
extension KeyframeTrackContent where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Never: KeyframeTrackContent { public typealias Value = Never }
extension Never: Animatable { public typealias AnimatableData = EmptyAnimatableData }

public protocol Keyframes<Value> {
  associatedtype Value
  associatedtype Body: Keyframes
  var body: Body { get }
#if !APX_CLIENT
  func _apxPartTracks(_ from: Value) -> [_ApxKeyframeTrack<Value>]
#endif
}
extension Keyframes {
  public func _apxPartTracks(_ from: Value) -> [_ApxKeyframeTrack<Value>] { (body._apxPartTracks(from as! Body.Value) as? [_ApxKeyframeTrack<Value>]) ?? [] }
}
extension Keyframes where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Never: Keyframes {}

public struct LinearKeyframe<Value: Animatable>: KeyframeTrackContent {
  public typealias Body = Never
  public let _apxPartFrames: [_ApxKeyframe<Value>]
  public init(_ to: Value, duration: TimeInterval, timingCurve: UnitCurve = .linear) { _apxPartFrames = [.init(kind: .linear(timingCurve), to: to, duration: duration)] }
}
public struct CubicKeyframe<Value: Animatable>: KeyframeTrackContent {
  public typealias Body = Never
  public let _apxPartFrames: [_ApxKeyframe<Value>]
  public init(_ to: Value, duration: TimeInterval, startVelocity: Value? = nil, endVelocity: Value? = nil) { _apxPartFrames = [.init(kind: .cubic(startVelocity, endVelocity), to: to, duration: duration)] }
}
public struct SpringKeyframe<Value: Animatable>: KeyframeTrackContent {
  public typealias Body = Never
  public let _apxPartFrames: [_ApxKeyframe<Value>]
  /// Without a duration as long as the spring takes to settle.
  public init(_ to: Value, duration: TimeInterval? = nil, spring: Spring = Spring(), startVelocity: Value? = nil) {
    _apxPartFrames = [.init(kind: .spring(spring, startVelocity), to: to, duration: duration ?? min(spring.settlingDuration, 1e6))]
  }
}
public struct MoveKeyframe<Value: Animatable>: KeyframeTrackContent {
  public typealias Body = Never
  public let _apxPartFrames: [_ApxKeyframe<Value>]
  public init(_ to: Value) { _apxPartFrames = [.init(kind: .move, to: to, duration: 0)] }
}
public struct _ApxKeyframeList<Value: Animatable>: KeyframeTrackContent {
  public typealias Body = Never
  public let _apxPartFrames: [_ApxKeyframe<Value>]
}
@resultBuilder public struct KeyframeTrackContentBuilder<Value: Animatable> {
  public static func buildExpression<K: KeyframeTrackContent>(_ expression: K) -> K where K.Value == Value { expression }
  public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> { _ApxKeyframeList(_apxPartFrames: components.flatMap(\._apxPartFrames)) }
  public static func buildEither<First: KeyframeTrackContent, Second: KeyframeTrackContent>(first component: First) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second> where First.Value == Value, Second.Value == Value { .init(_apxPartFrames: component._apxPartFrames) }
  public static func buildEither<First: KeyframeTrackContent, Second: KeyframeTrackContent>(second component: Second) -> KeyframeTrackContentBuilder<Value>.Conditional<Value, First, Second> where First.Value == Value, Second.Value == Value { .init(_apxPartFrames: component._apxPartFrames) }
  public static func buildPartialBlock<K: KeyframeTrackContent>(first: K) -> K where K.Value == Value { first }
  public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> { _ApxKeyframeList(_apxPartFrames: accumulated._apxPartFrames + next._apxPartFrames) }
  public static func buildBlock() -> some KeyframeTrackContent<Value> { _ApxKeyframeList<Value>(_apxPartFrames: []) }
  public struct Conditional<ConditionalValue, First: KeyframeTrackContent, Second: KeyframeTrackContent>: KeyframeTrackContent where First.Value == Second.Value, First.Value == ConditionalValue {
    public typealias Body = Never
    public typealias Value = ConditionalValue
    public let _apxPartFrames: [_ApxKeyframe<ConditionalValue>]
  }
}

public struct KeyframeTrack<Root, Value: Animatable, Content: KeyframeTrackContent>: Keyframes where Value == Content.Value {
  public typealias Body = Never
  /// What it changes is the whole; `Value` is the name of its parameter for the part.
  @_implements(Keyframes, Value) public typealias _ApxWhole = Root
  let path: WritableKeyPath<Root, Value>, content: Content
  public init(_ keyPath: WritableKeyPath<Root, Value>, @KeyframeTrackContentBuilder<Value> content: () -> Content) { path = keyPath; self.content = content() }
  public func _apxPartTracks(_ from: Root) -> [_ApxKeyframeTrack<Root>] {
    let c = _ApxKeyframeCurve(from[keyPath: path], content._apxPartFrames), path = path
    return [.init(duration: c.duration, write: { r, t in r[keyPath: path] = c.value(t) })]
  }
}
extension KeyframeTrack where Root == Value {
  public init(@KeyframeTrackContentBuilder<Root> content: () -> Content) { path = \.self; self.content = content() }
}
public struct _ApxKeyframeTracks<Value>: Keyframes {
  public typealias Body = Never
  let make: (Value) -> [_ApxKeyframeTrack<Value>]
  public func _apxPartTracks(_ from: Value) -> [_ApxKeyframeTrack<Value>] { make(from) }
}
@resultBuilder public struct KeyframesBuilder<Value> {
  public static func buildExpression<K: Keyframes>(_ expression: K) -> K where K.Value == Value { expression }
  /// Keyframes that stand there without a track are one of the whole value.
  public static func buildFinalResult<Content: KeyframeTrackContent>(_ component: Content) -> KeyframeTrack<Value, Value, Content> where Content.Value == Value { KeyframeTrack { component } }
  public static func buildFinalResult<Content: Keyframes>(_ component: Content) -> Content where Content.Value == Value { component }
  public static func buildExpression<Content: KeyframeTrackContent>(_ expression: Content) -> Content where Content.Value == Value { expression }
  public static func buildPartialBlock<K: Keyframes>(first: K) -> K where K.Value == Value { first }
  public static func buildPartialBlock<K: KeyframeTrackContent>(first: K) -> K where K.Value == Value { first }
  public static func buildPartialBlock(accumulated: some Keyframes<Value>, next: some Keyframes<Value>) -> some Keyframes<Value> { _ApxKeyframeTracks { accumulated._apxPartTracks($0) + next._apxPartTracks($0) } }
  public static func buildPartialBlock(accumulated: some KeyframeTrackContent<Value>, next: some KeyframeTrackContent<Value>) -> some KeyframeTrackContent<Value> { _ApxKeyframeList(_apxPartFrames: accumulated._apxPartFrames + next._apxPartFrames) }
  public static func buildArray(_ components: [some KeyframeTrackContent<Value>]) -> some KeyframeTrackContent<Value> where Value: Animatable { _ApxKeyframeList<Value>(_apxPartFrames: components.flatMap(\._apxPartFrames)) }
  public static func buildBlock() -> some Keyframes<Value> { _ApxKeyframeTracks<Value> { _ in [] } }
}

/// The value along the keyframes of one track. UNDOCUMENTED: the velocity in a cubic keyframe that says none: at its start that of the one
/// before at its end, at its end that of the line from its start to the end of the next cubic one, and none at the ends of the track.
struct _ApxKeyframeCurve<V: Animatable> {
  typealias D = V.AnimatableData
  private struct Part { var began: Double, length: Double, from: D, to: D, start: D, end: D, kind: _ApxKeyframe<V>.Kind }
  private var parts: [Part] = [], last: V
  private(set) var duration = 0.0
  init(_ from: V, _ k: [_ApxKeyframe<V>]) {
    last = k.last?.to ?? from
    var at = from.animatableData, v = D.zero
    for (i, f) in k.enumerated() {
      let to = f.to.animatableData
      var p = Part(began: duration, length: max(0, f.duration), from: at, to: to, start: v, end: .zero, kind: f.kind)
      switch f.kind {
      case .linear(let c): p.end = p.length > 0 ? (to - at).scaled(by: c.velocity(at: 1) / p.length) : .zero
      case .cubic(let s, let e):
        if let s { p.start = s.animatableData }
        if let e { p.end = e.animatableData } else if i + 1 < k.count, case .cubic(let s2, _) = k[i + 1].kind {
          let l = p.length + k[i + 1].duration
          p.end = s2?.animatableData ?? (l > 0 ? (k[i + 1].to.animatableData - at).scaled(by: 1 / l) : .zero)
        }
      case .spring(let s, let sv): if let sv { p.start = sv.animatableData }; p.end = s.velocity(target: to - at, initialVelocity: p.start, time: p.length)
      case .move: p.end = .zero
      }
      parts.append(p); duration += p.length; at = to; v = p.end
    }
  }
  func value(_ t: Double) -> V {
    guard t < duration, let p = parts.first(where: { t < $0.began + $0.length }) else { return last }
    var r = last
    r.animatableData = at(p, max(0, t - p.began)); return r
  }
  private func at(_ p: Part, _ t: Double) -> D {
    let x = t / p.length, d = p.to - p.from
    switch p.kind {
    case .linear(let c): return p.from + d.scaled(by: c.value(at: x))
    case .cubic: return p.from + d.scaled(by: x * x * (3 - 2 * x)) + p.start.scaled(by: p.length * x * (1 - x) * (1 - x)) + p.end.scaled(by: p.length * x * x * (x - 1))
    case .spring(let s, _): return p.from + s.value(target: d, initialVelocity: p.start, time: t)
    case .move: return p.to
    }
  }
}
public struct KeyframeTimeline<Value> {
  private let from: Value, tracks: [_ApxKeyframeTrack<Value>]
  public init(initialValue: Value, @KeyframesBuilder<Value> content: () -> some Keyframes<Value>) { self.init(initialValue, content()) }
  init(_ v: Value, _ k: some Keyframes<Value>) { from = v; tracks = k._apxPartTracks(v) }
  public var duration: TimeInterval { tracks.map(\.duration).max() ?? 0 }
  public func value(time: TimeInterval) -> Value { var v = from; for t in tracks { t.write(&v, max(0, time)) }; return v }
  public func value(progress: Double) -> Value { value(time: progress * duration) }
}

public struct KeyframeAnimator<Value, KeyframePath: Keyframes, Content: View>: View where Value == KeyframePath.Value {
  public typealias Body = Never
  let start: Value, repeats: Bool, trigger: PhaseAnimator<Int, EmptyView>.AnyHashableOrNot?, content: (Value) -> Content, keyframes: (Value) -> KeyframePath
  nonisolated public init(initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
    start = initialValue; repeats = repeating; trigger = nil; self.content = content; self.keyframes = keyframes
  }
  nonisolated public init(initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (Value) -> Content, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath) {
    start = initialValue; repeats = false; self.trigger = .init(trigger); self.content = content; self.keyframes = keyframes
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    guard let n = old as? _ApxKeyframeNode<Value, KeyframePath, Content> else { let n = _ApxKeyframeNode(v, cx); n.update(); if v.trigger == nil { n.start() }; return n }
    n.take(v, cx); return n
  }
}
final class _ApxKeyframeNode<V, K: Keyframes, C: View>: _ApxNode where V == K.Value {
  private var value: KeyframeAnimator<V, K, C>, now: V, line: KeyframeTimeline<V>?, began: Double?
  init(_ v: KeyframeAnimator<V, K, C>, _ cx: _ApxContext) { value = v; now = v.start; super.init(cx) }
  func take(_ v: KeyframeAnimator<V, K, C>, _ cx: _ApxContext) {
    let changed = v.trigger.map { t in value.trigger.map { !t.same($0.value) } ?? true } ?? false, starts = v.trigger == nil && v.repeats && !value.repeats
    value = v; context = cx; isWaiting = false; update()
    if changed || (starts && line == nil) { start() }
  }
  override func update() { only(_apxTracking(self) { value.content(now) }, context) }
  func start() {
    let runs = line != nil
    line = KeyframeTimeline(now, value.keyframes(now)); began = nil
    if !runs { frame() }
  }
  private func frame() {
    _ApxAnimator.shared.nextFrame(finite: !value.repeats) { [weak self] t in
      guard let self, self.isAlive, let line = self.line else { return }
      if self.began == nil { self.began = t }
      let length = line.duration, at = t - self.began!
      self.now = line.value(time: at)
      if at >= length {
        self.line = nil
        if self.value.repeats, length > 0 { self.now = self.value.start; self.start() }
      } else { self.frame() }
      self.invalidate(Transaction())
    }
  }
}
extension View {
  nonisolated public func keyframeAnimator<Value>(initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
    KeyframeAnimator(initialValue: initialValue, repeating: repeating, content: { content(PlaceholderContentView(content: self), $0) }, keyframes: keyframes)
  }
  nonisolated public func keyframeAnimator<Value>(initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping @Sendable (PlaceholderContentView<Self>, Value) -> some View, @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>) -> some View {
    KeyframeAnimator(initialValue: initialValue, trigger: trigger, content: { content(PlaceholderContentView(content: self), $0) }, keyframes: keyframes)
  }
}

// MARK: The clock

public enum TimelineScheduleMode: Hashable, Sendable { case normal, lowFrequency }
public protocol TimelineSchedule {
  associatedtype Entries: Sequence where Entries.Element == Date
  typealias Mode = TimelineScheduleMode
  func entries(from startDate: Date, mode: Mode) -> Entries
}
public struct _ApxDates: Sequence, IteratorProtocol {
  var at: Date, step: TimeInterval
  public mutating func next() -> Date? { defer { at = at.addingTimeInterval(step) }; return at }
}
/// UNDOCUMENTED: what no step at all means. Dates that do not go on would never come to the one that counts now.
private func _apxStep(_ s: Double) -> Double { s > 0 ? max(s, 0.001) : 1.0 / 60 }
public struct EveryMinuteTimelineSchedule: TimelineSchedule {
  public init() {}
  /// The first is the minute that is going on.
  public func entries(from startDate: Date, mode: Mode) -> _ApxDates {
    _ApxDates(at: Date(timeIntervalSinceReferenceDate: (startDate.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60), step: 60)
  }
}
public struct PeriodicTimelineSchedule: TimelineSchedule {
  private let start: Date, interval: TimeInterval
  public init(from startDate: Date, by interval: TimeInterval) { start = startDate; self.interval = _apxStep(interval) }
  public func entries(from startDate: Date, mode: Mode) -> _ApxDates {
    let passed = max(0, (startDate.timeIntervalSince(start) / interval).rounded(.down))
    return _ApxDates(at: start.addingTimeInterval(passed * interval), step: interval)
  }
}
public struct AnimationTimelineSchedule: TimelineSchedule {
  let interval: Double, isPaused: Bool
  public init(minimumInterval: Double? = nil, paused: Bool = false) { interval = minimumInterval.map(_apxStep) ?? 1.0 / 60; isPaused = paused }
  public struct Entries: Sequence, IteratorProtocol {
    var dates: _ApxDates, isPaused: Bool, first = true
    public mutating func next() -> Date? { if isPaused && !first { return nil }; first = false; return dates.next() }
  }
  public func entries(from startDate: Date, mode: Mode) -> Entries { Entries(dates: _ApxDates(at: startDate, step: interval), isPaused: isPaused) }
}
public struct ExplicitTimelineSchedule<Entries: Sequence>: TimelineSchedule where Entries.Element == Date {
  private let dates: Entries
  public init(_ dates: Entries) { self.dates = dates }
  public func entries(from startDate: Date, mode: Mode) -> Entries { dates }
}
extension TimelineSchedule where Self == EveryMinuteTimelineSchedule { @inlinable public static var everyMinute: EveryMinuteTimelineSchedule { EveryMinuteTimelineSchedule() } }
extension TimelineSchedule where Self == PeriodicTimelineSchedule { @inlinable public static func periodic(from startDate: Date, by interval: TimeInterval) -> PeriodicTimelineSchedule { PeriodicTimelineSchedule(from: startDate, by: interval) } }
extension TimelineSchedule where Self == AnimationTimelineSchedule {
  @inlinable public static var animation: AnimationTimelineSchedule { AnimationTimelineSchedule() }
  @inlinable public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> AnimationTimelineSchedule { AnimationTimelineSchedule(minimumInterval: minimumInterval, paused: paused) }
}
extension TimelineSchedule { @inlinable public static func explicit<S: Sequence>(_ dates: S) -> ExplicitTimelineSchedule<S> where Self == ExplicitTimelineSchedule<S>, S.Element == Date { ExplicitTimelineSchedule(dates) } }

public struct TimelineView<Schedule: TimelineSchedule, Content> {
  public struct Context {
    public enum Cadence: Comparable, Sendable { case live, seconds, minutes }
    public let date: Date
    public let cadence: Cadence
    public func invalidateTimelineContent() {}           // for a watch whose screen is always on
  }
  let schedule: Schedule, content: (Context) -> Content
}
extension TimelineView: View where Content: View {
  public typealias Body = Never
  @_disfavoredOverload nonisolated public init(_ schedule: Schedule, @ViewBuilder content: @escaping (Context) -> Content) { self.schedule = schedule; self.content = content }
  @inlinable nonisolated public init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
    self.init(schedule) { (context: Context) -> Content in content(unsafeBitCast(context, to: TimelineViewDefaultContext.self)) }
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxTimelineNode<Schedule, Content> ?? _ApxTimelineNode(v, cx)
    n.take(v, cx, old === n); return n
  }
}
public typealias TimelineViewDefaultContext = TimelineView<EveryMinuteTimelineSchedule, Never>.Context
/// `settle` waits for no entry of it: a clock is never done.
final class _ApxTimelineNode<S: TimelineSchedule, C: View>: _ApxNode, _ApxTellsTime {
  private var value: TimelineView<S, C>, dates: S.Entries.Iterator, date: Date, coming: Date?, timer: AnyObject?, watch: Int?
  init(_ v: TimelineView<S, C>, _ cx: _ApxContext) { value = v; date = Date(); dates = v.schedule.entries(from: date, mode: .normal).makeIterator(); super.init(cx); _ApxClock.watch(self) }
  func take(_ v: TimelineView<S, C>, _ cx: _ApxContext, _ again: Bool) {
    let same = again && _apxSame(value.schedule, v.schedule)
    value = v; context = cx; isWaiting = false
    if !same { begin(); look() }
    update()
  }
  private func begin() { dates = value.schedule.entries(from: Date(), mode: .normal).makeIterator(); if let d = dates.next() { date = d }; coming = dates.next() }
  /// The schedule from the new time on: one that was made before may have millions of entries until then, and none when the clock went back.
  func clockWasSet() {
    begin(); look()
    if !children.isEmpty { invalidate(Transaction()) }
  }
  override func update() {
    let seconds = coming.map { $0.timeIntervalSince(date) } ?? 0
    only(_apxTracking(self) { value.content(.init(date: date, cadence: seconds >= 60 ? .minutes : seconds >= 1 ? .seconds : .live)) }, context)
  }
  /// The last entry that has passed is the one to show.
  private func look() {
    timer = nil
    let now = Date(), was = date
    while let c = coming, c <= now { date = c; coming = dates.next() }
    if date != was && !children.isEmpty { _apxEndlessly { invalidate(Transaction()) } }
    let wait = coming.map { $0.timeIntervalSince(now) }
    if let wait, wait < 0.1 { if watch == nil { watch = _ApxAnimator.shared.watch { [weak self] _ in self?.look() } } } else {
      if let watch { _ApxAnimator.shared.unwatch(watch); self.watch = nil }
      if let wait { timer = _apxTimer(wait) { [weak self] in if let self, self.isAlive { self.look() } } }
    }
  }
  override func end() { _ApxClock.forget(self); if let watch { _ApxAnimator.shared.unwatch(watch); self.watch = nil }; timer = nil; super.end() }
}

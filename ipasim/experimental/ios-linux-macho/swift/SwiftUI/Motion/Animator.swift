// What is moving: every animated value of every tree, brought to its next place once a frame, before the frame is drawn.
//
// A change goes on from where the value is on the screen. The run of a value holds its new value and, for each change that is still going on,
// how much of that change is not there yet: what is shown is the new value and the sum of those. So changes that overlap add up without a
// jump, and a spring that follows a spring goes on with its velocity.
import Foundation

public final class _ApxAnimator {
  nonisolated(unsafe) static let shared = _ApxAnimator()
  class Run {
    final weak var node: _ApxNode?
    final let key: Int, number: Int
    init(_ n: _ApxNode, _ k: Int, _ i: Int) { node = n; key = k; number = i }
    /// To the time `now`; false: it is at its end.
    func step(_ now: Double) -> Bool { false }
    func stop() {}
    var isEndless: Bool { false }
  }
  private struct Key: Hashable { var node: ObjectIdentifier, key: Int }
  private var runs: [Key: Run] = [:], number = 0
  private var frames: [(finite: Bool, run: (Double) -> Void)] = [], watchers: [Int: (Double) -> Void] = [:]
  /// The time of the last frame, while there are any.
  private(set) var now: Double?

  func find(_ n: _ApxNode, _ k: Int) -> Run? {
    if runs.isEmpty { return nil }
    let r = runs[Key(node: ObjectIdentifier(n), key: k)]
    return r?.node === n ? r : nil                    // a new node can stand where one was freed
  }
  func add(_ n: _ApxNode, _ k: Int, _ make: (Int) -> Run) {
    number += 1
    let r = make(number), old = runs.updateValue(r, forKey: Key(node: ObjectIdentifier(n), key: k))
    old?.stop()                                      // of a node that was freed, or of another type: somebody may wait for its end
    wake()
  }
  func remove(_ n: _ApxNode, _ k: Int) { if let r = runs.removeValue(forKey: Key(node: ObjectIdentifier(n), key: k)) { r.stop() } }
  /// The nodes of a tree that ended: nobody sees them any more.
  func sweep() { for (k, r) in runs where !(r.node?.isAlive ?? false) { runs[k] = nil; r.stop() } }
  /// Once, with the next frame. `finite`: `settle` waits for it.
  func nextFrame(finite: Bool = true, _ f: @escaping (Double) -> Void) { frames.append((finite, f)); wake() }
  /// Every frame until `unwatch`; `settle` does not wait.
  func watch(_ f: @escaping (Double) -> Void) -> Int { number += 1; watchers[number] = f; wake(); return number }
  func unwatch(_ n: Int) { watchers[n] = nil; wake() }

  var isBusy: Bool { !runs.isEmpty || !frames.isEmpty || !watchers.isEmpty }
  var isFinite: Bool { frames.contains { $0.finite } || runs.values.contains { !$0.isEndless } }
  func wake() { _apxFrames(isBusy, isFinite); if !isBusy { now = nil } }

  func tick(_ t: Double) {
    now = t; _apxHoldActions()
    defer { _apxLetActions() }
    let f = frames; frames = []
    for x in f { x.run(t) }
    for (_, w) in watchers.sorted(by: { $0.key < $1.key }) { w(t) }
    sweep()
    for (k, r) in runs.sorted(by: { $0.value.number < $1.value.number }) where runs[k] === r && !r.step(t) {
      if runs[k] === r { runs[k] = nil }
      r.stop()
    }
    wake()
  }
}

final class _ApxValueRun<V: Animatable>: _ApxAnimator.Run {
  typealias D = V.AnimatableData
  private struct Part {
    var animation: Animation, change: D, began: Double?, context: AnimationContext<D>, left: D, groups: [_ApxAnimationGroup], isLogical = false
  }
  private(set) var target: V
  private var parts: [Part] = [], apply: (V) -> Void
  /// Counts the values that it got, and its end.
  private var turns = 0
  init(_ n: _ApxNode, _ k: Int, _ i: Int, _ from: V, _ f: @escaping (V) -> Void) { target = from; apply = f; super.init(n, k, i) }
  override var isEndless: Bool { !parts.isEmpty && parts.allSatisfy { $0.animation.isEndless || $0.groups.contains { $0.isEndless } } }

  var shown: V {
    if parts.isEmpty { return target }
    var v = target, d = target.animatableData
    for p in parts { d -= p.left }
    v.animatableData = d; return v
  }
  /// To another value. Without an animation of its own the change is there at once, while what is still going on goes on.
  func go(to new: V, _ t: Transaction, _ f: @escaping (V) -> Void) {
    apply = f; turns += 1
    var change = new.animatableData - target.animatableData
    target = new
    guard let a = t.animation else {
      return
    }
    // UNDOCUMENTED: what repeats for ever ends when the value is animated anew, from where it is.
    for p in parts where p.animation.isEndless { change += p.left }
    let over = parts.filter { $0.animation.isEndless }
    parts.removeAll { $0.animation.isEndless }
    let env = node?.context.environment ?? EnvironmentValues(), now = _ApxAnimator.shared.now
    var p = Part(animation: a, change: change, began: now, context: AnimationContext(environment: env), left: change, groups: t.groups)
    if let i = parts.indices.last, let now, let began = parts[i].began, parts[i].change != .zero {
      var c = parts[i].context; c.isLogicallyComplete = false
      if a.shouldMerge(previous: parts[i].animation, value: parts[i].change, time: now - began, context: &c) {
        p.context = c; p.change += parts[i].left; p.left = p.change
        // UNDOCUMENTED: into a round that comes again for ever they do not follow, or they would never be told.
        if !t.groups.contains(where: \.isEndless) { for g in parts[i].groups where g.waitsForRemoval { g.enter(); p.groups.append(g) } }
        parts[i].change = .zero; parts[i].left = .zero        // it only counts the time for those that wait for it
      }
    }
    for g in t.groups { g.enter() }
    parts.append(p)
    for o in over { for g in o.groups { g.leave(o.isLogical) } }     // last, as the app may be told of it at once
  }
  override func step(_ now: Double) -> Bool {
    guard node?.isAlive ?? false else { return false }
    for i in parts.indices {
      if parts[i].began == nil { parts[i].began = now }
      // An animation of the app's own runs with a copy, so that nothing of ours is lent, and may bring another value, or the end of this run.
      var context = parts[i].context
      let was = turns
      let change = parts[i].change, at = parts[i].animation.animate(value: change, time: max(0, now - parts[i].began!), context: &context)
      if turns != was { return !parts.isEmpty }
      parts[i].context = context
      if let at { parts[i].left = change - at } else { parts[i].left = .zero }
      if (at == nil || parts[i].context.isLogicallyComplete) && !parts[i].isLogical { parts[i].isLogical = true; for g in parts[i].groups { g.logical() } }
      if at == nil { for g in parts[i].groups { g.removed() }; parts[i].groups = []; parts[i].began = -1 }
    }
    parts.removeAll { $0.began == -1 }
    apply(shown)
    return !parts.isEmpty
  }
  private func drop() { turns += 1; let p = parts; parts = []; for x in p { for g in x.groups { g.leave(x.isLogical) } } }
  override func stop() { drop() }
}

/// Those who wait for the end of the animations that one change starts: `withAnimation(_:completionCriteria:_:completion:)`.
final class _ApxAnimationGroup {
  let waitsForRemoval: Bool, isEndless: Bool
  private var done: (() -> Void)?, open = 1, running = 0, moving = 0
  init(removal: Bool = false, endless: Bool = false, _ f: @escaping () -> Void) { waitsForRemoval = removal; isEndless = endless; done = f }
  /// A tree that has the change to come.
  func hold() { open += 1 }
  /// All that the change could start is started.
  func close() { open -= 1; look() }
  func enter() { running += 1; moving += 1 }
  func logical() { running -= 1; look() }
  func removed() { moving -= 1; look() }
  func leave(_ wasLogical: Bool) { if !wasLogical { running -= 1 }; moving -= 1; look() }
  private func look() {
    guard open == 0, (waitsForRemoval ? moving : running) == 0, let f = done else { return }
    done = nil
    waitingActions.append(f)
    if held == 0 { _apxHoldActions(); _apxLetActions() }
  }
}
nonisolated(unsafe) private var waitingActions: [() -> Void] = [], held = 0
/// What waits for the end of animations runs after the turn or the frame in which they end.
func _apxHoldActions() { held += 1 }
func _apxLetActions() {
  held -= 1
  while held == 0, !waitingActions.isEmpty { waitingActions.removeFirst()() }
}

extension _ApxNode {
  /// The transaction of the change that the tree is taking in, as the modifiers around this node leave it: `animation(_:value:)`, `transaction`.
  final var nodeTransaction: Transaction {
    guard isAlive else { return Transaction() }
    var t = context.host.transaction, around: [_ApxTransactionScope] = []
    if context.host.scopes > 0 {
      var n: _ApxNode? = self
      while let x = n { if let s = x as? _ApxTransactionScope { around.append(s) }; n = x.above }
      for s in around.reversed() { s.change(&t) }
    }
    if t.disablesAnimations { t.animation = nil }
    return t
  }
  /// From where the value is on the screen now to `new`, by the animation of `t`, else at once. `apply` runs on each frame, sets the
  /// value and calls `sizeChanged` or draws. One run for a (node, key); ends with the node. `settle` waits for all that are not endless.
  /// Without `t` it is the transaction of the node.
  public final func animate<V: Animatable>(_ key: Int, to new: V, from old: V, _ t: Transaction? = nil, apply: @escaping (V) -> Void) {
    animate(key, to: new, from: old, t ?? nodeTransaction, keeps: false, apply)
  }
  final func animate<V: Animatable>(_ key: Int, to new: V, from old: V, _ t: Transaction, keeps: Bool, _ apply: @escaping (V) -> Void) {
    let all = _ApxAnimator.shared
    if let r = all.find(self, key) as? _ApxValueRun<V> {
      if t.animation == nil && !keeps && r.target.animatableData != new.animatableData { all.remove(self, key); apply(new); return }
      r.go(to: new, t, apply); apply(r.shown); return
    }
    guard t.animation != nil, isAlive, old.animatableData != new.animatableData else { apply(new); return }
    all.add(self, key) { i in let r = _ApxValueRun(self, key, i, old, apply); r.go(to: new, t, apply); return r }
    apply(old)
  }
  /// The value that is on its way there, while it is.
  final func shown<V: Animatable>(_ key: Int, _: V.Type) -> V? { (_ApxAnimator.shared.find(self, key) as? _ApxValueRun<V>)?.shown }
}
/// Keys of the runs that Core/ has: other nodes count from 0 up.
enum _ApxRunKey { static let frame = -1, modifier = -2, value = -3, layout = -4 }

/// A node that changes the transaction for what is in it.
protocol _ApxTransactionScope: _ApxNode { func change(_ t: inout Transaction) }

/// `value` interpolated, if its type is one that can be and a change is animated: `_ApxEachNode`, bodies and layouts ask for all of theirs.
/// Returns false, and does nothing, for the others.
func _apxAnimate<M>(_ n: _ApxNode, _ key: Int, from old: M, to new: M, _ apply: @escaping (M) -> Void) -> Bool {
  func go<A: Animatable>(_ o: A) -> Bool {
    if A.AnimatableData.self == EmptyAnimatableData.self { return false }
    let t = n.nodeTransaction
    if t.animation == nil && _ApxAnimator.shared.find(n, key) == nil { return false }
    n.animate(key, to: new as! A, from: o, t) { apply($0 as! M) }
    return true
  }
  guard n.context.host.mayAnimate || _ApxAnimator.shared.find(n, key) != nil, let a = old as? any Animatable else { return false }
  return go(a)
}
\n
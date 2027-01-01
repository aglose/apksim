// One tree in one view, and its turns: bodies, layout, views, actions.
import Foundation

/// What the host needs of the world. With UIKit: the kit's commit (PlatformUIKit.swift). In the native tests: the test.
public protocol _ApxHostPlatform: AnyObject {
  /// Runs `update` on the main thread before the screen is drawn next, and has the runner's `settle` wait for it.
  func schedule(_ update: @escaping () -> Void)
  /// `old` is what the last call gave; views in `v` that are not of ours stay, in front.
  func setSubviews(_ v: _ApxView, from old: [_ApxView], to new: [_ApxView])
  /// From the coordinates of a container to those of its window.
  func inWindow(_ v: _ApxView, _ r: CGRect) -> CGRect
  /// Without an animation that is going on around it.
  func still(_ body: () -> Void)
}

/// When an action runs that waits for the screen to be right: in this order, within one in the order in which they came.
public enum _ApxPhase: Int { case disappear, appear, change, preference, task, presentation }

/// One tree in one view: a hosting controller, a row, a page, a bar item. Main thread only.
public final class _ApxHost {
  /// The view owns the host, or both have the same owner.
  public private(set) weak var container: _ApxView?
  public let platform: any _ApxHostPlatform
  /// The view controller that the container stands in, for the controllers that are shown in the tree.
  public weak var controller: AnyObject?
  public private(set) var root: _ApxNode?
  /// Where the root goes in the container: without the safe area.
  public var bounds: () -> CGRect
  /// The whole of the container: how far a view may go that ignores the safe area. nil: there is none, `bounds` is all.
  public var outside: (() -> CGRect)?
  /// As `bounds`, and what the keyboard covers of it. nil: there is none.
  public var withoutKeyboard: (() -> CGRect)?
  /// Another tree's node in which this one stands (a page in its stack): it is told what may have changed there.
  public weak var owner: _ApxNode?
  /// Runs after each update of the screen: a container that sizes itself by its content, or reads preferences, listens here.
  public var updated: (() -> Void)?
  public internal(set) var needsLayout = false
  public private(set) var isFlushing = false, rounds = 0
  /// What is on its way out of the screen.
  var ghosts: [_ApxGhost] = []
  let matches = _ApxMatches()
  private(set) var given: [_ApxView] = []
  private var following: [(Transaction, () -> Void)] = []
  private var scheduled = false, coming: Transaction?, groups: [_ApxAnimationGroup] = []
  private var waiting: [(node: _ApxNode, depth: Int, number: Int)] = [], number = 0, sorted = true
  private var stale: [ObjectIdentifier: _ApxNode] = [:], rootIsStale = false
  private var actions: [(phase: _ApxPhase, run: () -> Void)] = []
  private var watchers: [ObjectIdentifier: _ApxWatcher] = [:]

  public init(_ v: _ApxView, _ p: any _ApxHostPlatform, bounds: @escaping () -> CGRect) { container = v; platform = p; self.bounds = bounds }

  /// A new root value, as `UIHostingController.rootView` gets one. State below survives where types agree.
  public func set<V: View>(_ v: V, _ env: EnvironmentValues) {
    _apxHoldActions(); defer { _apxLetActions() }     // the end of an animation is told when the values are in
    let was = root, t = Transaction.current
    if was != nil { expect(t); transaction = t }
    defer { transaction = Transaction() }
    let turns = was.map { $0.context.environment.layoutDirection != env.layoutDirection } ?? false
    let new = _ApxRoot._apxNode(_ApxRoot(content: v), was, _ApxContext(environment: env, host: self))
    if turns { new.directionChanged() }
    if new !== was { root = new; was?.end(); viewsChanged(nil); needsLayout = true }
    schedule()
  }
  /// Ends the tree, while the container goes on: its views disappear and its tasks are cancelled.
  public func end() { for g in ghosts { g.end() }; root?.end(); root = nil; viewsChanged(nil); flush() }
  deinit {
    scheduled = true                                 // nothing below may ask for a turn any more
    for g in ghosts { g.end() }
    root?.end()
    let left = actions, open = groups + following.flatMap { $0.0.groups }
    if !left.isEmpty { _apxOnMain { for a in left where a.phase == .disappear { a.run() } } }
    if !open.isEmpty { _apxOnMain { for g in open { g.close() } } }   // whoever waits for the end of an animation is told, also when nothing moved
  }
  /// The container has another size or safe area.
  public func boundsChanged() { root?.forgetPlaces(); root?.sizeChanged(); lookAgain(); needsLayout = true; schedule() }
  /// The size that the root wants for a proposal, brought up to date first.
  public func sizeThatFits(_ p: ProposedViewSize) -> CGSize {
    _apxHoldActions(); defer { _apxLetActions() }
    during(coming, runWaiting); return root?.size(p) ?? .zero
  }

  /// The transaction of the change that is being taken in; what `_ApxNode.transaction` starts from.
  private(set) var transaction = Transaction()
  /// Counts the changes: what a modifier found out of this one does not count for the next.
  private(set) var change = 0
  /// How many modifiers there are that may animate a change of their own.
  var scopes = 0
  var mayAnimate: Bool { transaction.animation != nil || scopes > 0 }
  /// Of the changes that come in one turn the last one that is animated says how.
  private func expect(_ t: Transaction) {
    if coming == nil || (!t.disablesAnimations && t.animation != nil) { coming = t }
    for g in t.groups where !groups.contains(where: { $0 === g }) { g.hold(); groups.append(g) }
  }
  private func during(_ t: Transaction?, _ f: () -> Void) {
    let was = transaction
    transaction = t ?? Transaction(); defer { transaction = was }
    withTransaction(transaction, f)
  }

  /// After the layout of this change, and with its transaction: the second half of an insertion or removal.
  func follow(_ t: Transaction, _ f: @escaping () -> Void) { for g in t.groups { g.hold() }; following.append((t, f)); schedule() }
  func still<R>(_ f: () -> R) -> R {
    let was = transaction
    transaction = Transaction(); defer { transaction = was }
    return withTransaction(transaction, f)
  }

  public func enqueue(_ n: _ApxNode, _ t: Transaction) {
    expect(t)
    if n.isWaiting { return }
    n.isWaiting = true
    var depth = 0, p = n.parent
    while let x = p { depth += 1; p = x.parent }
    number += 1; waiting.append((n, depth, number)); sorted = false
    schedule()
  }
  /// onAppear, onChange, task, presentations: after the screen is right. What they write is the next round.
  public func after(_ phase: _ApxPhase, _ f: @escaping () -> Void) { actions.append((phase, f)); schedule() }

  func ended(_ n: _ApxNode) { stale[ObjectIdentifier(n)] = nil }
  /// nil: the container itself.
  func viewsChanged(_ n: _ApxNode?) { if let n { if n.isAlive { stale[ObjectIdentifier(n)] = n } } else { rootIsStale = true }; schedule() }
  func watch(_ w: _ApxWatcher) { watchers[ObjectIdentifier(w)] = w }
  func unwatch(_ w: _ApxWatcher) { watchers[ObjectIdentifier(w)] = nil }

  /// What looks at the size of a scroll view.
  var lazies: [ObjectIdentifier: any _ApxLazy] = [:]
  /// One of them can take another away.
  private func lookAgain() { for (k, l) in lazies where lazies[k] != nil { l.look() } }
  /// In a layout, before the content of a scroll view is measured in its new room.
  func containerChanged() { lookAgain() }
  func windowMoved() {
    if isFlushing { return }                         // the layout that moved it looks at it anyway
    lookAgain()
    schedule(looking: true)
  }

  private var looks = false
  /// `looking`: nothing on the screen changed, but a value that a watcher may be waiting for.
  func schedule(looking: Bool = false) {
    if looking { looks = true }
    if scheduled { return }
    scheduled = true
    platform.schedule { [weak self] in self?.flush() }
  }

  /// Bodies, outermost first: an inner one may be gone or done by then.
  private func runWaiting() {
    while !waiting.isEmpty {
      if !sorted { waiting.sort { ($0.depth, $0.number) > ($1.depth, $1.number) }; sorted = true }
      let n = waiting.removeLast().node
      if n.isWaiting { n.isWaiting = false; n.update() }
    }
  }
  /// Every node, the outer ones first, and those of the trees that stand in them.
  public func visit(_ f: (_ApxNode) -> Void) {
    func go(_ n: _ApxNode) { f(n); for c in n.below { go(c) }; for t in n.trees { t.visit(f) } }
    if let root { go(root) }
  }
  private func layoutAndViews() {
    // A body made during layout (a GeometryReader) asks for another layout, which finds the same sizes.
    for _ in 0 ..< 10 where needsLayout {
      needsLayout = false
      root?.place(bounds())
      runWaiting()
    }
    for g in ghosts { if g.transit.owner?.isAlive != true { g.end() } else if let t = g.leaves { g.leaves = nil; during(t, g.place) } else { still(g.place) } }
    matches.settle()
    while rootIsStale || !stale.isEmpty {              // collecting can make wrappers, whose views are filled next
      let nodes = stale, all = rootIsStale
      stale = [:]; rootIsStale = false
      for n in nodes.values {
        guard n.isAlive, let v = n.view else { continue }
        var new: [_ApxView] = []
        for c in n.drawn { c.collect(&new) }
        haunt(n, &new)
        platform.setSubviews(v, from: n.given, to: new); n.given = new
      }
      if all, let container { var new: [_ApxView] = []; root?.collect(&new); haunt(nil, &new); platform.setSubviews(container, from: given, to: new); given = new }
    }
  }

  /// The views of what leaves, among those that stay: after the one that they came after.
  private func haunt(_ n: _ApxNode?, _ v: inout [_ApxView]) {
    for g in ghosts where g.isOutermost ? n == nil : n != nil && g.container === n {
      var old: [_ApxView] = []
      g.transit.node.collect(&old)
      let at = g.before.map { b in v.firstIndex { $0 === b }.map { $0 + 1 } ?? v.count } ?? 0
      v.insert(contentsOf: old, at: at)
    }
  }

  /// One turn. Actions that write state make another round, at most 10; what is left then waits for the next turn.
  public func flush() {
    if isFlushing { return }
    isFlushing = true; scheduled = true; _apxHoldActions()
    defer { isFlushing = false; _apxLetActions() }
    var again = Set<String>()
    for round in 0 ..< 10 {
      rounds += 1; _apxCount(.turns)
      if round == 9 { for w in waiting { again.insert(String(String(describing: type(of: w.node)).prefix { $0 != "<" })) }; if needsLayout { again.insert("layout") }; if !stale.isEmpty || rootIsStale { again.insert("views") }; if !following.isEmpty { again.insert("following") } }
      let changed = !waiting.isEmpty || !following.isEmpty || needsLayout || rootIsStale || !stale.isEmpty || looks
      looks = false
      var t = coming
      var waited = groups
      coming = nil; groups = []
      let late = following
      following = []
      for (l, f) in late {
        during(l, f); for g in l.groups { waited.append(g) }
        if t?.animation == nil { t = l }                 // what it changed is laid out below
      }
      during(t) { runWaiting(); layoutAndViews() }
      change += 1
      for g in waited { g.close() }
      if changed { for w in watchers.values.sorted(by: { $0.number < $1.number }) where watchers[ObjectIdentifier(w)] != nil { w.look() } }
      let now = actions.enumerated().sorted { ($0.element.phase.rawValue, $0.offset) < ($1.element.phase.rawValue, $1.offset) }
      actions = []
      if round == 9 { for a in now { again.insert("\(a.element.phase)") } }
      for a in now { a.element.run() }
      // A change that came while this one was taken in is over as well, but not told so: whoever waits for its end would wait for the next change, which would get its animation.
      if coming == nil && waiting.isEmpty && following.isEmpty && actions.isEmpty && !needsLayout && stale.isEmpty && !rootIsStale && !looks { scheduled = false; updated?(); return }
    }
    _apxGap("an update that changes state each time")
    if !_apxSaidLoop.contains(again) { _apxSaidLoop.insert(again); _apxNote("SwiftUI: what goes round in it: \(again.sorted().joined(separator: ", "))") }
    scheduled = false; schedule(); updated?()
  }
}

/// Something that looks at the whole tree below it after each update, before the actions run: `onPreferenceChange`.
class _ApxWatcher {
  private static var last = 0
  let number: Int
  init() { Self.last += 1; number = Self.last }
  func look() {}
}

/// What depends on the size of a container, and is asked to look when they change.
protocol _ApxLazy: _ApxNode { func look() }

/// The root of a tree: one element in the middle of the space, several one below the other.
struct _ApxRoot<Content: View>: View {
  var content: Content
  typealias Body = Never
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(_ApxRootLayout(), v.content, old, cx) }
}
struct _ApxRootLayout: Layout {
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    s.count == 1 ? s[0].sizeThatFits(p) : VStackLayout().sizeThatFits(proposal: p, subviews: s)
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    if s.count == 1 { s[0].place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: p); return }
    let stack = VStackLayout(), z = stack.sizeThatFits(proposal: p, subviews: s)
    stack.placeSubviews(in: CGRect(x: b.midX - z.width / 2, y: b.midY - z.height / 2, width: z.width, height: z.height), proposal: p, subviews: s)
  }
}

nonisolated(unsafe) private var _apxSaidLoop: Set<Set<String>> = []
nonisolated(unsafe) private var said: Set<String> = []
/// Something that is not there: never silent, but said once.
public func _apxGap(_ what: String) {
  _apxLock.lock(); let first = said.insert(what).inserted; _apxLock.unlock()
  if first { _apxGapSink("SwiftUI " + what) }
}

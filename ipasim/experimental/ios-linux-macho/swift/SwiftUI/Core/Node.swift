// The tree of nodes: what every other file is written against, with Host.swift and View.swift. DESIGN.md, section 4.
// Nothing in Core/ imports UIKit but PlatformUIKit.swift; `_ApxView` is a UIView, or a record in the native tests.
// Everything public of ours is called _Apx.../_apx...: a plain name would hide one of the app's own.
import Foundation

/// A place in the tree. Class and position are the identity of the view that made it; what it holds lives as long as it does.
open class _ApxNode {
  public internal(set) final weak var parent: _ApxNode?
  /// The wrapper that a modifier put around this element, if any: changes of size and views go up through it.
  final weak var wrapper: _ApxWrapper?
  /// The view of a transition around this child of a list.
  final weak var cover: _ApxHoleNode?
  final var above: _ApxNode? { wrapper ?? cover ?? parent }
  public final var children: [_ApxNode] = [] { didSet { childrenChanged(from: oldValue) } }
  public final var context: _ApxContext
  /// State, subscriptions, tasks, coordinators: by slot (the offset of a dynamic property, or a number of the node's own below 0).
  public final var slots: [Int: AnyObject] = [:]
  /// False from `end` on. What comes late, from another thread or a timer, asks before it touches the host.
  public private(set) final var isAlive = true
  final var isWaiting = false                       // in the host's queue
  /// A row that a container keeps, out of sight: what is below it does not appear with the page it is on.
  final var isHidden = false
  final var isNew = false                           // while it gets its first value: nothing above has asked it for a size yet
  final var given: [_ApxView] = []                  // what the host put into `view`
  private final var goal: CGRect?                   // the frame that `view` got last, or is on its way to

  public init(_ cx: _ApxContext) { context = cx }

  private final func childrenChanged(from old: [_ApxNode]) {
    for c in children { c.parent = self }
    if !children.isEmpty { mayGive() }
    if old.isEmpty { return }
    if children.count == old.count + 1 && zip(old, children).allSatisfy({ $0 === $1 }) { return }       // one more at the end: a row was made
    if old.count == 1 && children.count == 1 {
      if old[0] !== children[0] && old[0].parent === self { old[0].parent = nil; old[0].end() }
      return
    }
    let now = Set(children.map(ObjectIdentifier.init))
    for c in old where c.parent === self && !now.contains(ObjectIdentifier(c)) { c.parent = nil; c.end() }
  }

  // MARK: Structure

  /// All nodes that this one keeps: the children, and the wrappers that a modifier made around their elements.
  open var below: [_ApxNode] { children }
  /// What a container lays out. A node that is only structure (a body, a tuple, a branch, an environment) gives its children's.
  open var elements: [_ApxNode] { children.count == 1 ? children[0].elements : children.flatMap(\.elements) }
  /// The view that the node itself puts on the screen, or nil.
  open var view: _ApxView? { nil }
  /// Runs again what depends on state: called by the host for a node that asked with `invalidate`.
  open func update() {}
  /// The state that this node shows has changed. From any thread: the host brings it to the main one.
  public final func invalidate(_ t: Transaction? = nil) {
    let t = t ?? Transaction.current
    if _apxIsMain() { if isAlive { context.host.enqueue(self, t) }; return }
    _apxOnMain { [weak self] in if let self, self.isAlive { self.context.host.enqueue(self, t) } }
  }
  /// The place is gone: disappears, cancels, dismantles. Overrides call super, which goes on with the children.
  open func end() {
    if !isAlive { return }
    isAlive = false; isWaiting = false
    if view != nil { context.host.ended(self) }
    for c in children { c.end() }
    slots = [:]
  }

  /// `after` of the host, for what the kit or the app calls: what just ran may have taken this tree away, and the host with it.
  final func after(_ p: _ApxPhase, _ f: @escaping () -> Void) { if isAlive { context.host.after(p, f) } }

  // MARK: Layout. Sizes are kept by proposal until something below changes.

  private final var sizes: [_ApxAsked: CGSize] = [:]
  private final var placed: CGRect?
  /// The proposal that the node's size in `arrange` was the answer to.
  public private(set) final var asked = ProposedViewSize.unspecified
  public final func size(_ p: ProposedViewSize) -> CGSize {
    let key = _ApxAsked(p)
    if let s = sizes[key] { return s }
    _apxCount(.measured)
    let s = measure(p); sizes[key] = s; return s
  }
  /// What a node answers to a proposal. Never called twice for the same one unless something changed.
  open func measure(_ p: ProposedViewSize) -> CGSize { alone?.size(p) ?? .zero }
  /// `r` is in the coordinates of the nearest view above. Does nothing when neither `r` nor anything below has changed.
  public final func place(_ r: CGRect, _ p: ProposedViewSize? = nil) {
    if !isAlive { return }                          // it would ask a host that may be gone
    let p = p ?? ProposedViewSize(r.size)
    if placed == r && asked == p { return }
    _apxCount(.placed); placed = r; asked = p; arrange(r)
  }
  open func arrange(_ r: CGRect) { alone?.place(r, asked) }
  /// The one element of a node that is only structure.
  var alone: _ApxNode? { let e = elements; return e.count == 1 && e[0] !== self ? e[0] : nil }
  /// Where the node was placed last, in the coordinates of the nearest view above.
  public final var frame: CGRect? { placed }
  /// From the coordinates in which this node places what is in it to those that it is placed in itself: also in a scroll view, which has moved them.
  final func outward(_ r: CGRect) -> CGRect { if let v = view, placed != nil { let o = v.zero; return r.offsetBy(dx: o.x, dy: o.y) }; return r }
  /// A rectangle in the coordinates that this node was placed in, in those of the host's container.
  public final func inContainer(_ r: CGRect) -> CGRect {
    var r = r, n = above
    while let x = n { r = x.outward(r); n = x.above }
    return r
  }
  /// Where it is, but arranged anew.
  final func placeAgain() { if let r = placed { placed = nil; place(r, asked) } }
  /// Places it and all below again, where it is: what they were placed by is not only their rectangle.
  final func forgetPlaces() { placed = nil; for c in below { c.forgetPlaces() } }
  /// A stack leaves no room of its own beside it.
  var isSpacer: Bool { false }
  /// While it is being arranged such a node takes in what changes inside, and nobody around it learns of it (a GeometryReader makes its content then).
  final var absorbs = false
  /// A guide of this node in a size of its own, where something set one; nil: the guide's default.
  open func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { alone?.guide(k, d) }
  /// The answer of `measure` can have changed: this node and all above forget theirs.
  public final func sizeChanged() {
    if isNew || !isAlive { return }
    var n: _ApxNode? = self
    while let x = n {
      if x !== self && (x.absorbs || x.isNew) { return }
      x.sizes.removeAll(keepingCapacity: true); x.placed = nil; x.dropped(); n = x.above
    }
    context.host.needsLayout = true; context.host.schedule()
  }
  /// Something below changed its size or its elements: forget what was derived from them.
  func dropped() {}
  /// A view came, went or moved in the order: the nearest view above gets its subviews again.
  public final func viewsChanged() {
    if !isAlive { return }
    var n = above
    while let x = n, x.view == nil { n = x.above }
    context.host.viewsChanged(n)
  }
  /// Gives a view of this node its frame: the first one without animation, as it has not been anywhere before.
  public final func setFrame(_ v: _ApxView, _ r: CGRect) {
    giveDirection(v)
    guard let from = goal else { goal = r; context.host.platform.still { v.frame = r }; framed(r); return }
    if from == r { if v.frame != r && _ApxAnimator.shared.find(self, _ApxRunKey.frame) == nil { v.frame = r; framed(r) }; return }
    goal = r
    animate(_ApxRunKey.frame, to: r, from: sizeIsFixed ? CGRect(origin: from.origin, size: r.size) : from, nodeTransaction, keeps: true) { [unowned self, unowned v] r in
      let r = CGRect(x: r.origin.x, y: r.origin.y, width: max(0, r.width), height: max(0, r.height))      // a spring goes beyond nothing
      if v.frame != r { v.frame = r; framed(r) }
    }
  }
  /// The view has this frame now, on the way to another one or there: for what is drawn by size and is not a view's own work.
  open func framed(_ r: CGRect) {}
  /// A text is as large as its letters at once, and only its place is animated.
  open var sizeIsFixed: Bool { false }
  /// What is drawn inside this node, in order (a ZStack sorts by zIndex here).
  open var drawn: [_ApxNode] { children }
  /// Hosts of other trees that stand in this node: the pages of a stack, the content of a sheet. And of those what is on the screen now.
  open var trees: [_ApxHost] { [] }
  open var shownTrees: [_ApxHost] { trees }
  /// The views that go into the view above.
  public final func collect(_ out: inout [_ApxView]) { if let v = view { out.append(v) } else { for c in drawn { c.collect(&out) } } }

  // MARK: Values that go up

  /// The keys that nothing below gives a value for, until something new comes below. Bars and sheets ask a whole page for the few
  /// that they look at after every update, and all but a handful of its nodes have none to give.
  private final var without: [ObjectIdentifier] = []
  /// nil where nothing below sets one. An override that has nothing to give now but may later, though nothing came below it, answers with `orLater`.
  open func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? {
    if without.contains(ObjectIdentifier(k)) { return nil }
    _apxCount(.preferences)
    let around = _apxNotYet; _apxNotYet = false
    var r: K.Value?
    for c in below { if let v = c.preference(k) { if r == nil { r = v } else { K.reduce(value: &r!, nextValue: { v }) } } }
    if r == nil && !_apxNotYet { without.append(ObjectIdentifier(k)) }
    _apxNotYet = _apxNotYet || around
    return r
  }
  final func orLater<V>(_ v: V?) -> V? { if v == nil { _apxNotYet = true }; return v }
  /// Something is below that has not been asked yet.
  final func mayGive() { var n: _ApxNode? = self; while let x = n { if !x.without.isEmpty { x.without = [] }; n = x.parent } }
  /// A trait of an element, for the container that it stands in. A structure with one element answers for that one.
  open func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { alone?.trait(k) }
}

/// One of the nodes asked just now had nothing to give and may have later: none around it keeps the answer.
nonisolated(unsafe) private var _apxNotYet = false

/// Goes down by value. Two contexts are the same when their environments are the same object (see `_ApxEnvironmentNode`).
public struct _ApxContext {
  public var environment: EnvironmentValues
  /// Unsafe, as nodes end while their host is being freed. Afterwards none of them is alive, and only such a node may ask for it.
  public unowned(unsafe) var host: _ApxHost
  /// Set by a container with many rows for what stands directly in it: a ForEach then makes a row when it is asked for one (`_ApxRowSource`).
  public var rowsOnDemand = false
  public init(environment: EnvironmentValues, host: _ApxHost) { self.environment = environment; self.host = host }
  func same(_ o: _ApxContext) -> Bool { environment.head === o.environment.head && host === o.host && rowsOnDemand == o.rowsOnDemand }
  /// For the content of a container, which makes all its views.
  var inside: _ApxContext { var c = self; c.rowsOnDemand = false; return c }
}

/// Structure whose children are made anew or kept one by one: tuples, branches, ForEach, Group.
public class _ApxListNode: _ApxNode {
  /// The children that came with a transition (Motion/Transition.swift).
  final var transits: [ObjectIdentifier: _ApxTransit] = [:]
  private final var wasSet = false
  private final var covered: [_ApxNode] { transits.isEmpty ? children : children.map { transits[ObjectIdentifier($0)]?.node ?? $0 } }
  public override var elements: [_ApxNode] { transits.isEmpty ? super.elements : covered.flatMap(\.elements) }
  public override var drawn: [_ApxNode] { covered }
  public override func end() { if isAlive { for t in transits.values { t.node.end() }; transits = [:] }; super.end() }
  public func set(_ c: [_ApxNode]) {
    defer { wasSet = true }
    if c.count == children.count, zip(c, children).allSatisfy({ $0 === $1 }) { return }
    if wasSet { change(to: c) }
    children = c; sizeChanged(); viewsChanged()
  }
}

extension _ApxNode {
  /// Gives the node its only child: makes it, or brings the one that is there to a new value.
  func only<V: View>(_ v: V, _ cx: _ApxContext) {
    let was = children.first, k = V._apxNode(v, was, cx)
    if k !== was { children = [k]; sizeChanged(); k.viewsChanged() }
  }
}

/// A node with a UIView of its own: a label, a control, an app's view.
open class _ApxLeaf<V: _ApxView>: _ApxNode {
  public final let ui: V
  public init(_ v: V, _ cx: _ApxContext) { ui = v; super.init(cx) }
  open override var elements: [_ApxNode] { [self] }
  open override var view: _ApxView? { ui }
  open override func arrange(_ r: CGRect) { setFrame(ui, r) }
  /// Traits of what is inside are for the inside.
  open override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
}

/// A modifier of several views is one of each: `Group { a; b }.padding()` pads a and b. So a modifier that sizes, draws or marks
/// its content is a wrapper around each element, made by an `_ApxEachNode`. It is an element itself, and may have a view.
open class _ApxWrapper: _ApxNode {
  public final let inside: _ApxNode
  public init(_ e: _ApxNode, _ cx: _ApxContext) {
    inside = e; super.init(cx); e.wrapper = self
    if let v = view { _apxPassSafeArea(v); cx.host.viewsChanged(self) }
  }
  open override var elements: [_ApxNode] { [self] }
  open override var drawn: [_ApxNode] { [inside] }
  open override func measure(_ p: ProposedViewSize) -> CGSize { inside.size(p) }
  open override func arrange(_ r: CGRect) {
    if let v = view { setFrame(v, r); inside.place(CGRect(origin: .zero, size: r.size), asked) } else { inside.place(r, asked) }
  }
  open override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { inside.guide(k, d) }
  open override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { inside.trait(k) }
}

/// Such a node to a container that makes its rows one by one: it asks for the wrapper of an element, and never for `elements`.
protocol _ApxRowWrapper: _ApxNode { func wrap(_ e: _ApxNode) -> _ApxNode }

public final class _ApxEachNode<M, W: _ApxWrapper>: _ApxNode, _ApxRowWrapper {
  /// What the modifier is, and what of it is on the screen while a change of it is animated.
  private var modifier: M, now: M
  private var made: [ObjectIdentifier: W] = [:], list: [W]?
  private let new: (_ApxNode, _ApxContext) -> W, tune: (W, M) -> Void

  init(_ m: M, _ cx: _ApxContext, _ n: @escaping (_ApxNode, _ApxContext) -> W, _ t: @escaping (W, M) -> Void) {
    modifier = m; now = m; new = n; tune = t; super.init(cx)
  }
  private func show(_ m: M) { now = m; for w in made.values { tune(w, m) } }
  override func dropped() {
    list = nil
    for (id, w) in made where !w.inside.isAlive { w.end(); made[id] = nil }       // nobody may ask for `elements`: out of sight, or in rows
  }
  /// After the content its wrappers: they have what a background, an overlay or a mask shows. Those of before a change go with the next layout.
  public override var below: [_ApxNode] { children + (list ?? Array(made.values)) }
  private func wrapper(_ e: _ApxNode) -> W {
    if let w = made[ObjectIdentifier(e)], w.inside === e { return w }
    let w = new(e, context.inside); w.parent = self
    w.isNew = true; tune(w, now); w.isNew = false
    mayGive(); return w
  }
  func wrap(_ e: _ApxNode) -> _ApxNode { let w = wrapper(e); made[ObjectIdentifier(e)] = w; return w }
  public override var elements: [_ApxNode] {
    if let list { return list }
    var next: [ObjectIdentifier: W] = [:]
    let l = children.flatMap(\.elements).map { e -> W in let w = wrapper(e); next[ObjectIdentifier(e)] = w; return w }
    for (id, w) in made where next[id] !== w { w.end() }
    made = next; list = l; return l
  }
  public override func end() { if isAlive { for w in made.values { w.end() } }; super.end() }
  public override var drawn: [_ApxNode] { elements }
  /// `new` makes the wrapper, `tune` gives it a value: a first, a changed one, or the same one in another environment.
  /// It calls `sizeChanged` itself if the size depends on it.
  public static func make<C: View>(_ m: M, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, new: @escaping (_ApxNode, _ApxContext) -> W,
                                   tune: @escaping (W, M) -> Void) -> _ApxNode {
    guard let n = old as? _ApxEachNode<M, W> else { let n = _ApxEachNode(m, cx, new, tune); n.only(c, cx); return n }
    let was = n.modifier, changed = !n.context.same(cx) || !_apxSame(was, m)
    n.context = cx; n.modifier = m
    n.only(c, cx)
    if changed {
      for w in n.made.values { w.context = cx.inside }
      if !_apxAnimate(n, _ApxRunKey.modifier, from: was, to: m, { [unowned n] m in n.show(m) }) { n.show(m) }
    }
    return n
  }
}

// One drag from its lift to its end, and what the modifiers around the source and the destination have to say in it. The finger, the view that is
// lifted and the items' other forms are the kit's (Motion/Drops.swift), or a test's (Core/PlatformTest.swift).
import Foundation

/// What is dragged. `value`: as the app gave it, for a destination that wants just that type. `carried`: its form for all others, an NSItemProvider.
struct _ApxDragged { var value: Any?, id: AnyHashable? = nil, carried: AnyObject? = nil }
/// What a source drags when it is lifted.
struct _ApxDragOffer {
  /// Its own item; with an id alone where only a container knows what the item is.
  var item: () -> _ApxDragged?
  /// Whether a container around it is asked for the items first, and which.
  var asksContainer = false, space: Namespace.ID?
  /// What is under the finger instead of a picture of the source.
  var preview: AnyView?
}
/// What a destination does. Points are its own.
struct _ApxDrop {
  var accepts: ([_ApxDragged]) -> Bool, enter: ([_ApxDragged], CGPoint) -> Void = { _, _ in }
  /// What a drop here would be; nil: the destination does not say.
  var move: ([_ApxDragged], CGPoint) -> DropOperation? = { _, _ in nil }
  var exit: ([_ApxDragged], CGPoint) -> Void = { _, _ in }
  /// Calls the closure when it has all data, at once or later. False: nothing was taken.
  var perform: ([_ApxDragged], DropSession, @escaping () -> Void) -> Bool
}
func _apxItemID(_ v: Any) -> AnyHashable? {
  func id<I: Identifiable>(_ i: I) -> AnyHashable { AnyHashable(i.id) }
  if let i = v as? any Identifiable { return id(i) }
  return nil
}

// MARK: The source and the destination

final class _ApxDragWrapper: _ApxWrapper {
  let ui = _ApxDragView()
  var offer: _ApxDragOffer?
  private(set) var hand: _ApxDragHand?
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); hand = _ApxDragHand(self) }
  override var view: _ApxView? { ui }
  func set(_ o: _ApxDragOffer, _ on: Bool) { offer = o; hand?.isEnabled = on }
  override func end() { if isAlive { hand?.stop(); hand = nil; offer = nil }; super.end() }
}
struct _ApxDragModifier: ViewModifier {
  typealias Body = Never
  var offer: _ApxDragOffer
  init(_ o: _ApxDragOffer) { offer = o }
  init(_ item: @escaping () -> _ApxDragged?) { offer = _ApxDragOffer(item: item) }
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxDragWrapper>.make(m, c, old, cx, new: { _ApxDragWrapper($0, $1) }, tune: { w, m in w.set(m.offer, w.context.environment.isEnabled) })
  }
}
final class _ApxDropWrapper: _ApxWrapper {
  let ui = _ApxDragView()
  var drop: _ApxDrop?
  /// It takes what comes between rows: its place is the whole row, and a line says where.
  var isBetweenRows = false, unmark: (() -> Void)?
  private struct Known { weak var w: _ApxDropWrapper?; let number: Int }
  nonisolated(unsafe) private static var known: [ObjectIdentifier: Known] = [:], last = 0
  /// In the order in which they came.
  static var all: [_ApxDropWrapper] { known.values.sorted { $0.number < $1.number }.compactMap(\.w) }
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); Self.last += 1; Self.known[ObjectIdentifier(self)] = Known(w: self, number: Self.last) }
  override var view: _ApxView? { ui }
  override func end() { Self.known[ObjectIdentifier(self)] = nil; drop = nil; unmark?(); super.end() }
}
struct _ApxDropModifier: ViewModifier {
  typealias Body = Never
  var drop: _ApxDrop, isEnabled = true
  /// For a destination that has to know the row that it is in.
  var ofRow: ((_ApxDropWrapper) -> _ApxDrop)?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxDropWrapper>.make(m, c, old, cx, new: { _ApxDropWrapper($0, $1) }, tune: { w, m in
      w.isBetweenRows = m.ofRow != nil
      w.drop = m.isEnabled && w.context.environment.isEnabled ? m.ofRow?(w) ?? m.drop : nil
    })
  }
}

// MARK: What stands around them

/// Has something to say to a drag in its content, and is only structure.
final class _ApxMarkNode<T>: _ApxNode {
  var mark: T
  init(_ m: T, _ cx: _ApxContext) { mark = m; super.init(cx) }
}
struct _ApxMark<T>: ViewModifier {
  typealias Body = Never
  var mark: T
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxMarkNode<T> ?? _ApxMarkNode<T>(m.mark, cx)
    n.context = cx; n.mark = m.mark
    n.only(c, cx); return n
  }
}
struct _ApxDragContainer {
  let space: Namespace.ID?, takes: (AnyHashable) -> Bool, items: ([AnyHashable]) -> [_ApxDragged]
}
struct _ApxDragSelection { let space: Namespace.ID?, takes: (AnyHashable) -> Bool, ids: () -> [AnyHashable] }
struct _ApxDragListener { let tell: (DragSession) -> Void }
struct _ApxDropListener { let tell: (DropSession) -> Void }
struct _ApxDropChoice { let choose: (DropSession) -> DropConfiguration }

extension _ApxNode {
  /// The first thing found in the nodes around this one, the nearest first, also around the tree that it is in (a page, a row). By `parent`: `above`
  /// goes from wrapper to wrapper and past what is only structure.
  func findAround<R>(_ f: (_ApxNode) -> R?) -> R? {
    func outer(_ n: _ApxNode) -> _ApxNode? { n.parent ?? (n.isAlive ? n.context.host.owner : nil) }
    var n = outer(self)
    while let x = n { if let r = f(x) { return r }; n = outer(x) }
    return nil
  }
}
/// The nearest mark of a kind around `n` that speaks of it. UNDOCUMENTED: what stands around another source or destination, or another container, that
/// `n` is in speaks of that one, which is the closest to it.
private func mark<T, Outer: _ApxWrapper, M>(_: T.Type, around n: _ApxNode, but own: _ApxNode? = nil, until: _ApxEachNode<M, Outer>.Type) -> _ApxMarkNode<T>? {
  let itself = n.parent
  var isOutside = false
  let found = n.findAround { x -> _ApxNode? in
    if let m = x as? _ApxMarkNode<T> { return m }
    if x !== itself && x is _ApxEachNode<M, Outer> { return x }
    if isOutside && x is _ApxMarkNode<_ApxDragContainer> { return x }
    if x === own { isOutside = true }
    return nil
  }
  return found as? _ApxMarkNode<T>
}

// MARK: The course

/// Points are the window's. On the main thread.
final class _ApxDragCourse {
  nonisolated(unsafe) private static var last = 0
  let items: [_ApxDragged]
  private let source: _ApxDragWrapper, number: Int, index: Int, allowed: DropOperation.Set, listener: _ApxMarkNode<_ApxDragListener>?
  private struct Place { let w: _ApxDropWrapper, listener: _ApxMarkNode<_ApxDropListener>?, choice: _ApxMarkNode<_ApxDropChoice>? }
  private var over: Place?, operation = DropOperation.cancel, isOver = false, at: CGPoint
  /// The source may be gone from the screen by the time it is told of the end.
  private var origin: CGPoint

  /// nil: there is nothing to drag.
  init?(_ w: _ApxDragWrapper, at p: CGPoint) {
    guard w.isAlive, let offer = w.offer, let own = offer.item() else { return nil }
    var items = own.value == nil && own.carried == nil ? [] : [own], container: _ApxMarkNode<_ApxDragContainer>?
    if offer.asksContainer, let id = own.id {
      // UNDOCUMENTED: a view that names no namespace belongs to the nearest container whose items have such ids, whatever its namespace.
      container = w.findAround { n -> _ApxMarkNode<_ApxDragContainer>? in
        guard let c = n as? _ApxMarkNode<_ApxDragContainer>, c.mark.takes(id), offer.space == nil || c.mark.space == offer.space else { return nil }
        return c
      }
      if let container {
        let selection = container.findAround { n -> _ApxDragSelection? in
          guard let s = n as? _ApxMarkNode<_ApxDragSelection>, s.mark.takes(id), s.mark.space == nil || s.mark.space == container.mark.space else { return nil }
          return s.mark
        }
        let ids = selection?.ids() ?? []
        items = container.mark.items(ids.contains(id) ? ids : [id])
      }
    }
    if items.isEmpty { return nil }
    Self.last += 1
    self.items = items; source = w; number = Self.last; at = p
    index = own.id.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
    allowed = (mark(DragConfiguration.self, around: w, but: container, until: _ApxEachNode<_ApxDragModifier, _ApxDragWrapper>.self)?.mark ?? DragConfiguration()).suggested
    listener = mark(_ApxDragListener.self, around: w, but: container, until: _ApxEachNode<_ApxDragModifier, _ApxDragWrapper>.self)
    origin = .zero
    if let r = place(of: listener) { origin = r.origin }
    tell(.initial)
  }

  /// The view that listens; around several, or around rows that are not all made, the rectangle of those or of the source.
  private func place(of n: _ApxNode?) -> CGRect? {
    if let n, n.isAlive, !n.context.rowsOnDemand, let r = n.frameInWindow { return r }
    return source.isAlive ? source.frameInWindow : nil
  }
  private func tell(_ p: DragSession.Phase) {
    guard let listener, listener.isAlive else { return }
    if let r = place(of: listener) { origin = r.origin }
    listener.mark.tell(DragSession(id: DragSession.ID(number: number), location: CGPoint(x: at.x - origin.x, y: at.y - origin.y), phase: p, draggedItemIndex: index, ids: items.compactMap(\.id)))
  }
  private func session(_ o: Place, _ p: DropSession.Phase) -> DropSession {
    DropSession(id: DropSession.ID(number: number), phase: p, itemsCount: items.count, localSession: DropSession.LocalSession(ids: items.compactMap(\.id)),
                location: o.w.local(at), size: o.w.room, suggestedOperations: allowed)
  }
  private func tell(_ o: Place, _ p: DropSession.Phase) { if let l = o.listener, l.isAlive { l.mark.tell(session(o, p)) } }

  /// The innermost destination under the finger that takes the items; of two that are not in one another the one in front.
  private func destination() -> _ApxDropWrapper? {
    let under = _ApxDropWrapper.all.filter { w in w.isUnder(at, source) && w.drop?.accepts(items) == true }
    return under.filter { a in !under.contains { $0 !== a && $0.isInside(a) } }.reduce(nil) { a, b in a.map { b.isInFront(of: $0) ? b : $0 } ?? b }
  }
  private func leave() {
    guard let o = over else { return }
    over = nil
    o.w.drop?.exit(items, o.w.local(at))
    tell(o, .exiting)
  }
  /// Before the finger has gone far enough for a destination: only the source hears of it.
  func stir(at p: CGPoint) { at = p; tell(.active) }
  func move(to p: CGPoint) {
    if isOver { return }
    at = p
    let to = destination()
    if to !== over?.w {
      leave()
      if let to {
        let until = _ApxEachNode<_ApxDropModifier, _ApxDropWrapper>.self
        let o = Place(w: to, listener: mark(_ApxDropListener.self, around: to, until: until), choice: mark(_ApxDropChoice.self, around: to, until: until))
        over = o
        to.drop?.enter(items, to.local(p))
        tell(o, .entering)
      }
    }
    operation = .cancel
    if let o = over {
      // UNDOCUMENTED: a destination that does not choose copies, also where the source would let it move; a choice that the source did not suggest counts.
      if let said = o.w.drop?.move(items, o.w.local(p)) { operation = said } else if let c = o.choice, c.isAlive { operation = c.mark.choose(session(o, .active)).operation } else { operation = .copy }
      tell(o, .active)
    }
    tell(.active)
  }
  func drop(at p: CGPoint) {
    if isOver { return }
    move(to: p)
    guard let o = over, let d = o.w.drop, operation.isDrop else { finish(operation); return }
    isOver = true; over = nil
    tell(.ending(operation))
    // The data can be there at once or later, and is told after the end either way.
    var hasAll = false, hasEnded = false
    let completed = { [self] in tell(o, .dataTransferCompleted); tell(.dataTransferCompleted) }
    let isTaken = d.perform(items, session(o, .ended(operation))) {
      if hasAll { return }
      hasAll = true
      if hasEnded { completed() }
    }
    // UNDOCUMENTED: a destination that says it took nothing has cancelled the drop.
    let how = isTaken ? operation : .cancel
    tell(o, .ended(how)); tell(.ended(how))
    if !isTaken { hasAll = true; return }
    hasEnded = true
    if hasAll { completed() }
  }
  func cancel() { if !isOver { finish(.cancel) } }
  /// Nothing was dropped.
  private func finish(_ how: DropOperation) {
    isOver = true
    leave()
    tell(.ending(how)); tell(.ended(how))
  }
}

// MARK: Modifiers

extension View {
  /// What a destination may do with what is dragged from the closest source in this view: without it only copy.
  nonisolated public func dragConfiguration(_ configuration: DragConfiguration) -> some View { modifier(_ApxMark(mark: configuration)) }
  /// Asked whenever the drag moves over the closest destination in this view.
  nonisolated public func dropConfiguration(_ configuration: @escaping (DropSession) -> DropConfiguration) -> some View { modifier(_ApxMark(mark: _ApxDropChoice(choose: configuration))) }
  nonisolated public func onDragSessionUpdated(_ onUpdate: @escaping (DragSession) -> Void) -> some View { modifier(_ApxMark(mark: _ApxDragListener(tell: onUpdate))) }
  nonisolated public func onDropSessionUpdated(_ onUpdate: @escaping (DropSession) -> Void) -> some View { modifier(_ApxMark(mark: _ApxDropListener(tell: onUpdate))) }
  /// What a container in this view drags together when the finger takes one of them.
  nonisolated public func dragContainerSelection<ItemID: Hashable & Sendable>(_ selection: @autoclosure @escaping () -> Array<ItemID>, containerNamespace: Namespace.ID? = nil) -> some View {
    modifier(_ApxMark(mark: _ApxDragSelection(space: containerNamespace, takes: { $0.base is ItemID }, ids: { selection().map { AnyHashable($0) } })))
  }
  /// An item that only the container around it knows more of than its id.
  nonisolated public func draggable<ItemID: Hashable & Sendable>(containerItemID: ItemID, containerNamespace: Namespace.ID? = nil) -> some View {
    modifier(_ApxDragModifier(_ApxDragOffer(item: { _ApxDragged(value: nil, id: AnyHashable(containerItemID)) }, asksContainer: true, space: containerNamespace)))
  }
}

// Dragging things within the app: a long press lifts a view, the drop goes to the view under the finger. The kit here has no drag of its own.
// How it goes on is in Motion/DragCourse.swift, which knows nothing of the kit; here are the finger, and the items as the kit has them.
#if canImport(UIKit)
import CoreGraphics
import CoreTransferable
import Foundation
import UIKit
import UniformTypeIdentifiers

public struct DropInfo {
  public let location: CGPoint
  let items: [NSItemProvider]
  public func hasItemsConforming(to contentTypes: [UTType]) -> Bool { !itemProviders(for: contentTypes).isEmpty }
  public func itemProviders(for contentTypes: [UTType]) -> [NSItemProvider] { _apxTaken(items, contentTypes) }
}
private func _apxTaken(_ items: [NSItemProvider], _ types: [UTType]) -> [NSItemProvider] { items.filter { i in types.contains { i.hasItemConformingToTypeIdentifier($0.identifier) } } }
public struct DropProposal: Sendable { public let operation: DropOperation; public init(operation: DropOperation) { self.operation = operation } }
@MainActor @preconcurrency public protocol DropDelegate {
  func validateDrop(info: DropInfo) -> Bool
  func performDrop(info: DropInfo) -> Bool
  func dropEntered(info: DropInfo)
  func dropUpdated(info: DropInfo) -> DropProposal?
  func dropExited(info: DropInfo)
}
extension DropDelegate {
  public func validateDrop(info: DropInfo) -> Bool { true }
  public func dropEntered(info: DropInfo) {}
  public func dropUpdated(info: DropInfo) -> DropProposal? { nil }
  public func dropExited(info: DropInfo) {}
}

typealias _ApxDragView = _ApxTouchView
extension _ApxDragged {
  init(provider: NSItemProvider, value: Any? = nil, id: AnyHashable? = nil) { self.init(value: value, id: id, carried: provider) }
  var provider: NSItemProvider { carried as? NSItemProvider ?? NSItemProvider() }
}
extension _ApxDropWrapper {
  /// The row of a List that it is in.
  var cell: _ApxCellNode? {
    var n = above
    while let x = n { if let c = x as? _ApxCellNode { return c }; n = x.above }
    return nil
  }
  private var place: UIView { isBetweenRows ? cell?.ui ?? ui : ui }
  func local(_ p: CGPoint) -> CGPoint { place.convert(p, from: nil) }
  var room: CGSize { place.bounds.size }
  /// Not what a list has scrolled away under a bar or beyond its edge, and not what is in the picture under the finger.
  func isUnder(_ p: CGPoint, _ source: _ApxDragWrapper) -> Bool {
    guard ui.window != nil, (source.hand?.window ?? source.ui.window) === ui.window, place.bounds.contains(local(p)) else { return false }
    if let l = source.hand?.lifted, ui.isDescendant(of: l) { return false }
    var v = place
    while let up = v.superview {
      if up.clipsToBounds && !up.bounds.contains(up.convert(p, from: nil)) || v.isHidden { return false }
      for s in up.subviews.reversed() {
        if s === v { break }
        if s is UINavigationBar || s is UITabBar || s is UIToolbar, !s.isHidden, s.bounds.contains(s.convert(p, from: nil)) { return false }
      }
      v = up
    }
    return true
  }
  /// Where neither is in the other.
  func isInFront(of o: _ApxDropWrapper) -> Bool {
    func path(_ v: UIView) -> [UIView] { var all = [v]; while let up = all.last!.superview { all.append(up) }; return all.reversed() }
    let a = path(place), b = path(o.place)
    guard let i = zip(a, b).enumerated().first(where: { $1.0 !== $1.1 })?.offset, i > 0 else { return a.count > b.count }
    if a[i].layer.zPosition != b[i].layer.zPosition { return a[i].layer.zPosition > b[i].layer.zPosition }
    let all = a[i - 1].subviews
    return all.firstIndex { $0 === a[i] } ?? 0 > all.firstIndex { $0 === b[i] } ?? 0
  }
  func isInside(_ o: _ApxDropWrapper) -> Bool { ui.isDescendant(of: o.ui) }
}
/// The long press on a source, and the picture of it under the finger.
final class _ApxDragHand: NSObject {
  private unowned let w: _ApxDragWrapper
  private let press = UILongPressGestureRecognizer()
  private(set) var lifted: UIView?
  private var course: _ApxDragCourse?, preview: _UIHostingView<AnyView>?
  /// From the finger to the middle of what is lifted.
  private var away = CGSize.zero
  /// Where the finger was at first. UNDOCUMENTED: before it has gone 10 points nothing under it hears of the drag, and letting go drops nothing.
  private var start = CGPoint.zero, hasMoved = false
  /// What the user sees and presses where the source itself is not seen: the button of a tab.
  private(set) weak var stand: UIView?
  /// Where the drag began. The source can leave it while the finger is down, when a tab opens under the drag.
  private(set) weak var window: UIWindow?
  init(_ w: _ApxDragWrapper) { self.w = w; super.init(); press.addTarget(self, action: #selector(go)); w.ui.addGestureRecognizer(press) }
  var isEnabled: Bool { get { press.isEnabled } set { if press.isEnabled != newValue { press.isEnabled = newValue } } }
  func stand(in v: UIView) {
    if stand === v { return }
    (stand ?? w.ui).removeGestureRecognizer(press)
    stand = v; v.addGestureRecognizer(press)
  }
  /// The app's preview, centered over the source as documented, or a picture of the source.
  private func picture(in window: UIWindow) -> UIView? {
    guard let p = w.offer?.preview else { return (stand ?? w.ui).snapshotView(afterScreenUpdates: false) }
    let v = _UIHostingView(rootView: p)
    v.given = w.context.environment; v.keepsToSafeArea = false; v.backgroundColor = .clear
    v.frame.size = v.sizeThatFits(window.bounds.size)
    preview = v; return v
  }
  /// The source leaves the screen, in the middle of an update of it: the drag is told of its end after that.
  func stop() {
    press.removeTarget(self, action: #selector(go))
    (stand ?? w.ui).removeGestureRecognizer(press)
    if let c = finish() { _apxOnMain { c.cancel() } }
  }
  private func finish() -> _ApxDragCourse? { defer { course = nil }; spring = nil; wait?.invalidate(); wait = nil; lifted?.removeFromSuperview(); lifted = nil; preview?.host.end(); preview = nil; return course }
  private weak var spring: UIControl?
  private var wait: Timer?
  /// `springLoadingBehavior`: a button or a tab that the drag stays over is pressed. UNDOCUMENTED: after 0.8 seconds, and once.
  private func rest(at p: CGPoint) {
    var v = window?.hitTest(p, with: nil), found: UIControl?
    while let x = v, found == nil {
      if let b = x as? _ApxButtonView, b.isEnabled, b.isSpring() { found = b } else if let b = x as? UIControl, b.subviews.contains(where: { ($0 as? _ApxTabPlate)?.isSpring == true }) { found = b }
      v = x.superview
    }
    if found === spring { return }
    spring = found; wait?.invalidate()
    wait = found.map { b in Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak b] _ in MainActor.assumeIsolated { b?.sendActions(for: .touchUpInside) } } }
  }
  private func lift(to p: CGPoint) { lifted?.center = CGPoint(x: p.x + away.width, y: p.y + away.height) }
  @objc private func go() {
    let p = press.location(in: nil)
    switch press.state {
    case .began:
      guard let c = _ApxDragCourse(w, at: p) else { return }
      course = c
      let source = stand ?? w.ui, middle = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil)
      away = CGSize(width: middle.x - p.x, height: middle.y - p.y)
      window = source.window
      if let window, let s = picture(in: window) {
        s.isUserInteractionEnabled = false; s.alpha = 0.8; s.accessibilityElementsHidden = true
        window.addSubview(s); lifted = s
      }
      start = p; hasMoved = false
      lift(to: p); c.stir(at: p)
    case .changed:
      lift(to: p)
      if hypot(p.x - start.x, p.y - start.y) >= 10 { hasMoved = true }
      if hasMoved { course?.move(to: p); rest(at: p) } else { course?.stir(at: p) }
    case .ended: if hasMoved || hypot(p.x - start.x, p.y - start.y) >= 10 { finish()?.drop(at: p) } else { finish()?.cancel() }
    default: finish()?.cancel()
    }
  }
}

func _apxProvider<T: Transferable>(_ v: T) -> NSItemProvider { let p = NSItemProvider(); p.register(v); return p }
/// `id`: as the app names it; without one its own, if it has one.
private func dragged<T: Transferable>(_ v: T, _ id: AnyHashable? = nil) -> _ApxDragged { _ApxDragged(provider: _apxProvider(v), value: v, id: id ?? _apxItemID(v)) }
private func types<T: Transferable>(_: T.Type) -> [_ApxTransferPart<T>] { T._apxTransferParts.filter { $0.import != nil } }
private func isTaken<T: Transferable>(_ i: _ApxDragged, _ t: T.Type) -> Bool { i.value is T || types(t).contains { i.provider.hasItemConformingToTypeIdentifier($0.type.identifier) } }
private func load<T: Transferable>(_ i: _ApxDragged, _ done: @escaping (T?) -> Void) {
  if let v = i.value as? T { done(v); return }
  nonisolated(unsafe) let done = done
  _ = i.provider.loadTransferable(type: T.self) { r in _apxOnMain { done(try? r.get()) } }
}
/// All of them that can be had, in their order.
private func loadAll<T: Transferable>(_ items: [_ApxDragged], _ done: @escaping ([T]) -> Void) {
  var got = [T?](repeating: nil, count: items.count), left = items.count
  for (n, i) in items.enumerated() { load(i) { (v: T?) in got[n] = v; left -= 1; if left == 0 { done(got.compactMap { $0 }) } } }
}

extension View {
  nonisolated public func onDrag(_ data: @escaping () -> NSItemProvider) -> some View { modifier(_ApxDragModifier { _ApxDragged(provider: data()) }) }
  nonisolated public func onDrag<V: View>(_ data: @escaping () -> NSItemProvider, @ViewBuilder preview: () -> V) -> some View {
    modifier(_ApxDragModifier(_ApxDragOffer(item: { _ApxDragged(provider: data()) }, preview: AnyView(preview()))))
  }
  nonisolated public func draggable<T: Transferable>(_ payload: @autoclosure @escaping () -> T) -> some View { modifier(_ApxDragModifier { dragged(payload()) }) }
  nonisolated public func draggable<V: View, T: Transferable>(_ payload: @autoclosure @escaping () -> T, @ViewBuilder preview: () -> V) -> some View {
    modifier(_ApxDragModifier(_ApxDragOffer(item: { dragged(payload()) }, preview: AnyView(preview()))))
  }

  nonisolated public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider]) -> Bool) -> some View { onDrop(of: supportedContentTypes, isTargeted: isTargeted) { i, _ in action(i) } }
  nonisolated public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping (_ providers: [NSItemProvider], _ location: CGPoint) -> Bool) -> some View {
    modifier(_ApxDropModifier(drop: _ApxDrop(accepts: { !_apxTaken($0.map(\.provider), supportedContentTypes).isEmpty }, enter: { _, _ in isTargeted?.wrappedValue = true }, exit: { _, _ in isTargeted?.wrappedValue = false },
                                             perform: { i, s, done in
                                               let ok = action(_apxTaken(i.map(\.provider), supportedContentTypes), s.location)
                                               isTargeted?.wrappedValue = false
                                               done(); return ok                       // when the app has read the providers nobody hears of
                                             })))
  }
  nonisolated public func onDrop(of supportedContentTypes: [UTType], delegate: any DropDelegate) -> some View {
    func info(_ i: [_ApxDragged], _ p: CGPoint) -> DropInfo { DropInfo(location: p, items: i.map(\.provider)) }
    return modifier(_ApxDropModifier(drop: _ApxDrop(
      accepts: { i in MainActor.assumeIsolated { !_apxTaken(i.map(\.provider), supportedContentTypes).isEmpty && delegate.validateDrop(info: info(i, .zero)) } },
      enter: { i, p in MainActor.assumeIsolated { delegate.dropEntered(info: info(i, p)) } },
      move: { i, p in MainActor.assumeIsolated { delegate.dropUpdated(info: info(i, p))?.operation } },
      exit: { i, p in MainActor.assumeIsolated { delegate.dropExited(info: info(i, p)) } },
      perform: { i, s, done in
        let ok = MainActor.assumeIsolated { delegate.performDrop(info: info(i, s.location)) }
        done(); return ok
      })))
  }
  nonisolated public func dropDestination<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping (_ items: [T], _ location: CGPoint) -> Bool, isTargeted: @escaping (Bool) -> Void = { _ in }) -> some View {
    modifier(_ApxDropModifier(drop: _ApxDrop(
      accepts: { $0.contains { isTaken($0, T.self) } }, enter: { _, _ in isTargeted(true) }, exit: { _, _ in isTargeted(false) },
      perform: { items, s, done in
        var ok = true
        loadAll(items) { (got: [T]) in if !got.isEmpty { ok = action(got, s.location) }; done() }
        isTargeted(false)
        return ok                                                                  // of data that comes later the answer is too late
      })))
  }
  /// The one of iOS 26: what is done with the items was chosen before, by a `dropConfiguration`.
  nonisolated public func dropDestination<T: Transferable>(for type: T.Type = T.self, isEnabled: Bool = true, action: @escaping (_ items: [T], _ session: DropSession) -> Void) -> some View {
    modifier(_ApxDropModifier(drop: _ApxDrop(
      accepts: { $0.contains { isTaken($0, T.self) } },
      perform: { items, s, done in loadAll(items) { (got: [T]) in if !got.isEmpty { action(got, s) }; done() }; return true }), isEnabled: isEnabled))
  }
}

// MARK: Between the rows of a List

/// The line where the items would go. UNDOCUMENTED: what it looks like, and that the rows stay where they are.
private func markBetween(_ c: _ApxCellNode, _ w: _ApxDropWrapper, _ y: CGFloat) {
  guard let parent = c.ui.superview else { return }
  w.unmark?()
  let v = UIView(), f = c.ui.frame, below = y > c.ui.bounds.height / 2
  v.backgroundColor = .tintColor; v.isUserInteractionEnabled = false; v.layer.zPosition = 2; v.layer.cornerRadius = 1
  v.frame = CGRect(x: f.minX, y: (below ? f.maxY : f.minY) - 1, width: f.width, height: 2)
  parent.addSubview(v)
  w.unmark = { [weak w] in v.removeFromSuperview(); w?.unmark = nil }
}
extension DynamicViewContent {
  /// UNDOCUMENTED: only a List has places between its rows, and one without rows of this content has none.
  nonisolated private func inserting(_ accepts: @escaping ([_ApxDragged]) -> Bool, _ perform: @escaping ([_ApxDragged], Int, @escaping () -> Void) -> Bool) -> some DynamicViewContent {
    let none = _ApxDrop(accepts: { _ in false }, perform: { _, _, _ in false })
    return modifier(_ApxDropModifier(drop: none, ofRow: { w in
      let mark = { [weak w] (p: CGPoint) in if let w, let c = w.cell { markBetween(c, w, p.y) } }
      return _ApxDrop(accepts: { [weak w] i in w?.cell != nil && accepts(i) }, enter: { _, p in mark(p) }, move: { _, p in mark(p); return nil }, exit: { [weak w] _, _ in w?.unmark?() },
                      perform: { [weak w] items, s, done in
                        guard let w, let c = w.cell else { return false }
                        w.unmark?()
                        return perform(items, c.slot.index(in: w.parent) + (s.location.y > c.ui.bounds.height / 2 ? 1 : 0), done)
                      })
    }))
  }
  nonisolated public func onInsert(of supportedContentTypes: [UTType], perform action: @escaping (Int, [NSItemProvider]) -> Void) -> some DynamicViewContent {
    inserting({ !_apxTaken($0.map(\.provider), supportedContentTypes).isEmpty }) { items, at, done in action(at, _apxTaken(items.map(\.provider), supportedContentTypes)); done(); return true }
  }
  nonisolated public func dropDestination<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping ([T], Int) -> Void) -> some DynamicViewContent {
    inserting({ $0.contains { isTaken($0, T.self) } }) { items, at, done in loadAll(items) { (got: [T]) in if !got.isEmpty { action(got, at) }; done() }; return true }
  }
}

// MARK: Items of a container

extension View {
  /// Asked for the items when one of the views in it is dragged: for all that are selected, if that one is.
  nonisolated public func dragContainer<Item, Data>(for itemType: Item.Type = Item.self, in namespace: Namespace.ID? = nil, _ payload: @escaping (Array<Item.ID>) -> Data) -> some View
    where Item: Transferable, Item: Identifiable, Item == Data.Element, Data: Collection, Item.ID: Sendable {
    dragContainer(for: itemType, itemID: \Item.id, in: namespace, payload)
  }
  nonisolated public func dragContainer<ItemID, Item, Data>(for itemType: Item.Type = Item.self, itemID: KeyPath<Item, ItemID>, in namespace: Namespace.ID? = nil, _ payload: @escaping (Array<ItemID>) -> Data) -> some View
    where ItemID: Hashable, ItemID: Sendable, Item: Transferable, Item == Data.Element, Data: Collection {
    modifier(_ApxMark(mark: _ApxDragContainer(space: namespace, takes: { $0.base is ItemID }, items: { ids in
      payload(ids.compactMap { $0.base as? ItemID }).map { dragged($0, AnyHashable($0[keyPath: itemID])) }
    })))
  }

  // Of a container, or by themselves where there is none.
  nonisolated private func item<Item: Transferable>(in space: Namespace.ID?, _ id: @escaping (Item) -> AnyHashable, preview: AnyView? = nil, _ item: @escaping () -> Item?) -> some View {
    modifier(_ApxDragModifier(_ApxDragOffer(item: { item().map { dragged($0, id($0)) } }, asksContainer: true, space: space, preview: preview)))
  }
  nonisolated public func draggable<Item>(_ item: @autoclosure @escaping () -> Item) -> some View where Item: Transferable, Item: Identifiable, Item.ID: Sendable {
    self.item(in: nil, { AnyHashable($0.id) }, { () -> Item? in item() })
  }
  nonisolated public func draggable<Item, Preview>(_ item: @autoclosure @escaping () -> Item, @ViewBuilder preview: () -> Preview) -> some View where Item: Transferable, Item: Identifiable, Preview: View, Item.ID: Sendable {
    self.item(in: nil, { AnyHashable($0.id) }, preview: AnyView(preview()), { () -> Item? in item() })
  }
  nonisolated public func draggable<Item>(_ item: @autoclosure @escaping () -> Item, containerNamespace: Namespace.ID) -> some View where Item: Transferable, Item: Identifiable, Item.ID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0.id) }, { () -> Item? in item() })
  }
  nonisolated public func draggable<Item, Preview>(_ item: @autoclosure @escaping () -> Item, containerNamespace: Namespace.ID, @ViewBuilder preview: () -> Preview) -> some View where Item: Transferable, Item: Identifiable, Preview: View, Item.ID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0.id) }, preview: AnyView(preview()), { () -> Item? in item() })
  }
  nonisolated public func draggable<Item>(_ itemType: Item.Type = Item.self, containerNamespace: Namespace.ID? = nil, _ item: @escaping () -> Item?) -> some View where Item: Transferable, Item: Identifiable, Item.ID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0.id) }, item)
  }
  nonisolated public func draggable<Item>(_ itemType: Item.Type = Item.self, item: @autoclosure @escaping () -> Item?, containerNamespace: Namespace.ID? = nil) -> some View where Item: Transferable, Item: Identifiable, Item.ID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0.id) }, { () -> Item? in item() })
  }
  nonisolated public func draggable<Item, ItemID>(_ itemType: Item.Type = Item.self, id: KeyPath<Item, ItemID>, containerNamespace: Namespace.ID? = nil, _ payload: @escaping () -> Item?) -> some View where Item: Transferable, ItemID: Hashable, ItemID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0[keyPath: id]) }, payload)
  }
  nonisolated public func draggable<Item, ItemID>(_ itemType: Item.Type = Item.self, id: KeyPath<Item, ItemID>, item: @autoclosure @escaping () -> Item?, containerNamespace: Namespace.ID? = nil) -> some View where Item: Transferable, ItemID: Hashable, ItemID: Sendable {
    self.item(in: containerNamespace, { AnyHashable($0[keyPath: id]) }, { () -> Item? in item() })
  }
}
#endif

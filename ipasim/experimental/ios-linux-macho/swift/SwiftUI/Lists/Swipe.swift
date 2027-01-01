// What is behind a row of a List: `swipeActions`, or Delete where the rows have `onDelete`.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

struct _ApxSwipe { let isLeading: Bool, isFull: Bool, content: AnyView }
enum _ApxSwipeKey: _ViewTraitKey { static var defaultValue: [_ApxSwipe] { [] } }
/// UNDOCUMENTED: of several modifiers for one edge all count, the inner ones nearer to the edge.
final class _ApxSwipeWrapper: _ApxWrapper {
  var value: _ApxSwipe?
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? {
    if k != _ApxSwipeKey.self { return super.trait(k) }
    return (((super.trait(_ApxSwipeKey.self) ?? []) + [value].compactMap { $0 }) as! K.Value)
  }
}
private struct _ApxSwipeModifier: ViewModifier {
  typealias Body = Never
  let value: _ApxSwipe
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if cx.environment.swipeContainer == nil { return _ApxEachNode<Self, _ApxSwipeWrapper>.make(m, c, old, cx, new: { _ApxSwipeWrapper($0, $1) }, tune: { w, m in w.value = m.value }) }
    // Of several modifiers around each other the outer one moves the row, and shows what all of them say.
    return _ApxEachNode<Self, _ApxFreeRow>.make(m, c.environment(\.swipeContainer, nil), old, cx, new: { _ApxFreeRow($0, $1) }, tune: { w, m in w.value = m.value })
  }
}
extension View {
  public func swipeActions<T: View>(edge: HorizontalEdge = .trailing, allowsFullSwipe: Bool = true, @ViewBuilder content: () -> T) -> some View {
    modifier(_ApxSwipeModifier(value: _ApxSwipe(isLeading: edge == .leading, isFull: allowsFullSwipe, content: AnyView(content()))))
  }
  /// Its rows can be swiped although they are not in a List, which does by itself what this asks for.
  nonisolated public func swipeActionsContainer() -> some View { modifier(_ApxSwipeContainerModifier()) }
}

/// The buttons, in the room that the row leaves them. The first one is at the edge.
final class _ApxSwipeView: UIView {
  let isLeading: Bool, isFull: Bool, wanted: CGFloat
  private var buttons: [(view: UIButton, width: CGFloat)] = []
  private weak var node: (any _ApxSwipeRow)?
  /// nil: there are none at this edge.
  init?(_ n: any _ApxSwipeRow, leading: Bool) {
    let all = (n.trait(_ApxSwipeKey.self) ?? []).filter { $0.isLeading == leading }
    var found: [(action: _ApxAction, color: UIColor)] = []
    for s in all {
      let tree = AnyView._apxNode(s.content, nil, n.inside.context), own = n.inside.context.environment
      func go(_ x: _ApxNode) {
        guard let a = x as? _ApxActionNode else { for c in x.children { go(c) }; return }
        // A tint around the whole list is not one of the action.
        let e = x.context.environment, tint = e.tint.flatMap { t in own.tint.map { _apxSame($0, t) } ?? false ? nil : t }
        found.append((a.action, tint?.box.fill(e, 0).uiColor ?? (a.action.isDestructive ? .systemRed : .systemGray)))
      }
      go(tree); tree.end()
    }
    isFull = all.first?.isFull ?? true
    if !leading && !(n.trait(_ApxSwipeKey.self) ?? []).contains(where: { !$0.isLeading }) && n.canDelete {
      found.append((_ApxAction(title: "Delete", isDestructive: true, run: { [weak n] in n?.delete() }), .systemRed))
    }
    if found.isEmpty { return nil }
    isLeading = leading; node = n
    var width: CGFloat = 0
    for f in found {
      let b = UIButton(type: .custom)
      b.backgroundColor = f.color
      if let i = f.action.image as? UIImage { b.setImage(i, for: .normal); b.tintColor = .white; b.accessibilityLabel = f.action.title } else { b.setTitle(f.action.title, for: .normal) }
      b.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
      b.setTitleColor(.white, for: .normal)
      b.isEnabled = f.action.isEnabled
      let run = f.action.run, w = max(74, b.sizeThatFits(CGSize(width: 1000, height: 1000)).width + 30)
      b.addAction(UIAction { [weak n] _ in n?.box.close(); run() }, for: .touchUpInside)
      buttons.append((b, w)); width += w
    }
    wanted = width
    super.init(frame: .zero)
    clipsToBounds = true
    for b in buttons.reversed() { addSubview(b.view) }
    first_ = found[0].action.run
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  private var first_: () -> Void = {}
  /// The whole row has been swiped away.
  func first() { let run = first_; node?.box.close(); run() }

  func lay(_ w: CGFloat, _ h: CGFloat, _ open: CGFloat) {
    let onRight = isLeading == (node?.context.environment.layoutDirection == .rightToLeft)
    frame = CGRect(x: onRight ? w - open : 0, y: 0, width: open, height: h)
    let part = wanted > 0 ? open / wanted : 0
    var at: CGFloat = 0
    for (i, b) in buttons.enumerated() {
      let z = i == 0 && open > w * 0.6 && isFull ? open : b.width * part
      b.view.frame = CGRect(x: onRight ? open - at - z : at, y: 0, width: z, height: h)
      at += z
    }
  }
}

/// A row that can be moved aside for what is behind it: one of a List, or one in a container of the app's.
protocol _ApxSwipeRow: _ApxWrapper {
  var box: _ApxSwipeBox { get }
  /// How far it is moved.
  var shift: CGFloat { get set }
  var isLifted: Bool { get }
  var canDelete: Bool { get }
  func delete()
  func opens(_ on: Bool)
}
class _ApxSwipeBox: UIView, UIGestureRecognizerDelegate {
  weak var row: (any _ApxSwipeRow)?             // which can go while a finger is on the view
  private(set) var actions: _ApxSwipeView?
  private var from: CGFloat = 0
  init() {
    super.init(frame: .zero)
    let g = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
    g.delegate = self; g.maximumNumberOfTouches = 1; g.name = "apx.rowSwipe"   // ApxRowSwipeName
    addGestureRecognizer(g)
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }

  // MARK: Swiping, as a table view does it

  private var way: CGFloat { (actions?.isLeading ?? false) != (row?.context.environment.layoutDirection == .rightToLeft) ? 1 : -1 }
  override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
    guard let p = g as? UIPanGestureRecognizer, p.view === self else { return super.gestureRecognizerShouldBegin(g) }
    guard let node = row else { return false }
    let d = p.translation(in: self)
    if abs(d.x) <= abs(d.y) || node.isLifted { return false }
    if actions != nil && node.shift != 0 { return true }
    if node.context.environment.editMode?.wrappedValue.isEditing ?? false { return false }
    return prepare(leading: (d.x > 0) != (node.context.environment.layoutDirection == .rightToLeft))
  }
  private func prepare(leading: Bool) -> Bool {
    guard let node = row, let a = _ApxSwipeView(node, leading: leading) else { return false }
    actions?.removeFromSuperview()
    addSubview(a); actions = a
    a.lay(bounds.width, bounds.height, 0)
    node.opens(true); return true
  }
  func open(leading: Bool) {
    if !prepare(leading: leading) { return }
    slide(to: way * actions!.wanted)
  }
  private func slide(to x: CGFloat, then: (() -> Void)? = nil) {
    UIView.animate(withDuration: 0.25, animations: { self.row?.shift = x }, completion: { _ in then?() })
  }
  func close(animated: Bool = true) {
    row?.opens(false)
    guard let a = actions else { return }
    actions = nil
    if !animated { row?.shift = 0; a.removeFromSuperview(); return }
    UIView.animate(withDuration: 0.25, animations: { self.row?.shift = 0; a.lay(self.bounds.width, self.bounds.height, 0) }, completion: { _ in a.removeFromSuperview() })
  }
  @objc private func swiped(_ g: UIPanGestureRecognizer) {
    guard let node = row, let a = actions else { return }
    let w = bounds.width
    switch g.state {
    case .began: from = node.shift
    case .changed:
      var open = max(0, way * (from + g.translation(in: self).x))
      let over = open - a.wanted
      if over > 0 && !a.isFull { open = a.wanted + over / (1 + over / 60) }
      node.shift = way * min(open, w)
    case .ended:
      let open = way * node.shift, speed = way * g.velocity(in: self).x
      if a.isFull && open > max(w * 0.6, a.wanted + 30) { slide(to: way * w); a.first() }
      else if open + speed * 0.1 > a.wanted / 2 && open > 10 { slide(to: way * a.wanted) }
      else { close() }
    default: close()
    }
  }
}

// MARK: Rows outside of a List

/// What `swipeActionsContainer` gives its rows: which of them is open.
final class _ApxSwipeContainer: _ApxScrollHook {
  private weak var opened: _ApxFreeRow?
  private var at = CGPoint.zero, watch: _ApxTouchWatch?
  func opens(_ r: _ApxFreeRow, _ on: Bool) {
    if on, opened !== r {
      opened?.ui.close(); opened = r; at = scroll?.geometry.contentOffset ?? .zero
      let w = _ApxTouchWatch { [weak self] t in if let r = self?.opened, !r.ui.bounds.contains(t.location(in: r.ui)) { r.ui.close() } }
      watch = w; r.ui.window?.addGestureRecognizer(w)
    } else if !on, opened === r { opened = nil; if let watch { watch.view?.removeGestureRecognizer(watch) }; watch = nil }
  }
  override func moved(_ s: _ApxScrollNode) { if s.geometry.contentOffset != at { opened?.ui.close() } }
}
/// Told of each touch that begins, and takes none.
final class _ApxTouchWatch: UIGestureRecognizer {
  private let began: (UITouch) -> Void
  init(_ f: @escaping (UITouch) -> Void) { began = f; super.init(target: nil, action: nil); cancelsTouchesInView = false; delaysTouchesEnded = false }
  override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) { state = .failed; if let t = t.first { began(t) } }
}
private struct _ApxSwipeContainerModifier: ViewModifier {
  typealias Body = Never
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSwipeContainerNode ?? _ApxSwipeContainerNode(cx), one = n.container
    n.context = cx
    n.only(c.hooked(one, { _ in }).environment(\.swipeContainer, one), cx); return n
  }
}
private final class _ApxSwipeContainerNode: _ApxNode { let container = _ApxSwipeContainer() }
extension EnvironmentValues {
  private enum Container {}
  var swipeContainer: _ApxSwipeContainer? { get { self[_ApxKey(Container.self, nil)] } set { self[_ApxKey(Container.self, nil)] = newValue } }
}
final class _ApxFreeSwipeBox: _ApxSwipeBox {
  /// The content of an open row does not act: a tap on it closes the row, as in a List.
  override func hitTest(_ p: CGPoint, with event: UIEvent?) -> UIView? {
    guard let v = super.hitTest(p, with: event) else { return nil }
    return row?.shift != 0 && !(actions.map(v.isDescendant) ?? false) ? self : v
  }
  override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { if row?.shift != 0 { close() } else { super.touchesEnded(t, with: e) } }
}
final class _ApxFreeRow: _ApxWrapper, _ApxSwipeRow {
  let ui = _ApxFreeSwipeBox()
  var box: _ApxSwipeBox { ui }
  var value: _ApxSwipe?
  private var rect = CGRect.zero
  var shift: CGFloat = 0 { didSet { if shift != oldValue { lay() } } }
  var isLifted: Bool { false }
  var canDelete: Bool { false }
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); ui.clipsToBounds = false; ui.row = self }
  override var view: _ApxView? { ui }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? {
    if k != _ApxSwipeKey.self { return super.trait(k) }
    return (((super.trait(_ApxSwipeKey.self) ?? []) + [value].compactMap { $0 }) as! K.Value)
  }
  override func arrange(_ r: CGRect) { setFrame(ui, r); rect = r; lay() }
  private func lay() {
    inside.place(CGRect(x: shift, y: 0, width: rect.width, height: rect.height), asked)
    ui.clipsToBounds = shift != 0                              // only what is moved away is cut off at the sides
    ui.actions?.lay(rect.width, rect.height, abs(shift))
  }
  func delete() {}
  func opens(_ on: Bool) { context.environment.swipeContainer?.opens(self, on) }
  override func end() { if isAlive { ui.close(animated: false) }; super.end() }
}
#endif

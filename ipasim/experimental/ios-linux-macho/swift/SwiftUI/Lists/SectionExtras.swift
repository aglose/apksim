// What a section says beyond its rows: actions after them, its margins, and its letter in the index at the side of a list.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: Actions

/// A section, and the actions that stand after its rows. Outside a container that knows sections: after all of it.
/// Around several sections each has actions of its own, as with any modifier around several views. Its children: the content, the first actions, and those of the others.
final class _ApxSectionActionsNode: _ApxNode {
  /// Whose actions a child is: a section's, or those of the views before, between or after sections, which are one too.
  private struct Owner { weak var section: _ApxNode?; var loose: Int?; var isUsed = true }
  private var owners: [Owner?] = [nil], actions = AnyView(EmptyView())
  override var elements: [_ApxNode] { children.prefix(2).flatMap(\.elements) }
  func show(_ a: AnyView, _ content: _ApxNode) {
    actions = a
    let was = children, now = [content] + (was.isEmpty ? [AnyView._apxNode(a, nil, context)] : was.dropFirst().map { AnyView._apxNode(a, $0, context) })
    if was.count != now.count || !zip(was, now).allSatisfy({ $0 === $1 }) { children = now; sizeChanged(); viewsChanged() }
  }
  /// A container that knows sections asks for them one after the other, and says when it has them all.
  func actions(of section: _ApxNode?, loose: Int = 0) -> _ApxNode {
    let is_ = { (o: Owner?) -> Bool in if let o { if let section { return o.section === section }; return o.loose == loose }; return false }
    let i = owners.firstIndex(where: is_) ?? owners.firstIndex { $0 == nil } ?? owners.count, new = Owner(section: section, loose: section == nil ? loose : nil)
    if i == owners.count { owners.append(new); children.append(AnyView._apxNode(actions, nil, context)) } else { owners[i] = new }
    return children[i + 1]
  }
  func hasAll() {
    var now = children, all = owners
    for i in owners.indices.reversed() where owners[i].map({ !$0.isUsed && $0.section?.isAlive != true }) ?? false {
      if i == 0 { now[1] = AnyView._apxNode(actions, nil, context); all[0] = nil } else { now.remove(at: i + 1); all.remove(at: i) }
    }
    let isOther = now.count != children.count || now[1] !== children[1]
    owners = all.map { o in var o = o; o?.isUsed = false; return o }
    if isOther { children = now }
  }
}
struct _ApxSectionActions: ViewModifier {
  typealias Body = Never
  let actions: AnyView
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSectionActionsNode ?? _ApxSectionActionsNode(cx)
    n.context = cx; n.show(m.actions, C._apxNode(c, n.children.first, cx)); return n
  }
}
extension View {
  nonisolated public func sectionActions<Content: View>(@ViewBuilder content: () -> Content) -> some View { modifier(_ApxSectionActions(actions: AnyView(content()))) }
}
extension SectionConfiguration {
  /// Those of `sectionActions`, all as one view.
  public struct Actions: View {
    public typealias Body = Never
    let nodes: [_ApxNode]
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _VariadicView_Children._apxNode(.init(nodes: v.nodes), old, cx) }
  }
}
extension SectionConfiguration.Actions: @unchecked Sendable {}

// MARK: Margins and insets, edge by edge

/// nil: as the list has it.
struct _ApxEdgeLengths: Equatable {
  var top: CGFloat?, leading: CGFloat?, bottom: CGFloat?, trailing: CGFloat?
  init() {}
  init(_ e: Edge.Set, _ n: CGFloat?) { top = e.contains(.top) ? n : nil; leading = e.contains(.leading) ? n : nil; bottom = e.contains(.bottom) ? n : nil; trailing = e.contains(.trailing) ? n : nil }
  func over(_ o: Self) -> Self { var r = self; r.top = top ?? o.top; r.leading = leading ?? o.leading; r.bottom = bottom ?? o.bottom; r.trailing = trailing ?? o.trailing; return r }
  func over(_ i: EdgeInsets) -> EdgeInsets { EdgeInsets(top: top ?? i.top, leading: leading ?? i.leading, bottom: bottom ?? i.bottom, trailing: trailing ?? i.trailing) }
}
extension EnvironmentValues {
  private enum Margins {}
  private enum Letter {}
  private enum Shown {}
  var listSectionMargins: _ApxEdgeLengths { get { self[_ApxKey(Margins.self, .init())] } set { self[_ApxKey(Margins.self, .init())] = newValue } }
  var sectionIndexLabel: Text? { get { self[_ApxKey(Letter.self, nil)] } set { self[_ApxKey(Letter.self, nil)] = newValue } }
  var sectionIndexVisibility: Visibility { get { self[_ApxKey(Shown.self, .automatic)] } set { self[_ApxKey(Shown.self, .automatic)] = newValue } }
}
enum _ApxRowInsetsKey: _ViewTraitKey { static var defaultValue: _ApxEdgeLengths { .init() } }
final class _ApxRowInsetsWrapper: _ApxWrapper {
  var value = _ApxEdgeLengths()
  override func trait<T: _ViewTraitKey>(_ k: T.Type) -> T.Value? {
    if k != _ApxRowInsetsKey.self { return super.trait(k) }
    return ((super.trait(_ApxRowInsetsKey.self) ?? .init()).over(value) as! T.Value)
  }
}
struct _ApxRowInsetsModifier: ViewModifier {
  typealias Body = Never
  let value: _ApxEdgeLengths
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxRowInsetsWrapper>.make(m, c, old, cx, new: { _ApxRowInsetsWrapper($0, $1) }, tune: { w, m in if w.value != m.value { w.value = m.value; w.sizeChanged() } })
  }
}
extension View {
  /// Both around a section and around a whole list, where it holds for all sections.
  nonisolated public func listSectionMargins(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View { transformEnvironment(\.listSectionMargins) { $0 = _ApxEdgeLengths(edges, length).over($0) } }
  /// UNDOCUMENTED: it counts for its edges whether `listRowInsets(_:)` stands inside or outside.
  nonisolated public func listRowInsets(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View { modifier(_ApxRowInsetsModifier(value: _ApxEdgeLengths(edges, length))) }
  nonisolated public func sectionIndexLabel(_ label: Text?) -> some View { environment(\.sectionIndexLabel, label) }
  nonisolated public func sectionIndexLabel(_ label: LocalizedStringKey) -> some View { sectionIndexLabel(Text(label)) }
  @_disfavoredOverload nonisolated public func sectionIndexLabel<S: StringProtocol>(_ label: S?) -> some View { sectionIndexLabel(label.map { Text($0) }) }
  nonisolated public func listSectionIndexVisibility(_ visibility: Visibility) -> some View { environment(\.sectionIndexVisibility, visibility) }
}

#if canImport(UIKit)
import UIKit

// MARK: The index

/// Letters one below the other at the trailing side. A touch on one goes to its section.
final class _ApxSectionIndex: UIView {
  private var letters: [String] = [], isTurned = false
  var picked: (Int) -> Void = { _ in }
  private let step: CGFloat = 14
  private var last = -1
  init() { super.init(frame: .zero); backgroundColor = .clear; isOpaque = false; contentMode = .redraw; isAccessibilityElement = true; accessibilityLabel = "Section index"; accessibilityTraits = .adjustable }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  func show(_ l: [String], _ tint: UIColor) { tintColor = tint; if l != letters { letters = l; setNeedsDisplay() } }
  private var top: CGFloat { max(0, (bounds.height - step * CGFloat(letters.count)) / 2) }
  /// Where there is no room for all of them, they stand closer.
  private var pitch: CGFloat { letters.isEmpty ? step : min(step, bounds.height / CGFloat(letters.count)) }
  override func draw(_ r: CGRect) {
    let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: tintColor ?? .systemBlue]
    for (i, l) in letters.enumerated() {
      let z = (l as NSString).size(withAttributes: a)
      (l as NSString).draw(at: CGPoint(x: (bounds.width - z.width) / 2, y: top + pitch * CGFloat(i) + (pitch - z.height) / 2), withAttributes: a)
    }
  }
  private func touch(_ t: Set<UITouch>) {
    guard let p = t.first?.location(in: self), !letters.isEmpty else { return }
    let i = min(max(Int(((p.y - top) / pitch).rounded(.down)), 0), letters.count - 1)
    if i != last { last = i; picked(i) }
  }
  /// A finger that goes along the letters scrolls nothing: neither the list nor what that is in. Asked of the view that is touched, also before it has heard of the touch.
  override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { !(g is UIPanGestureRecognizer) || g is UIScreenEdgePanGestureRecognizer }
  override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { last = -1; touch(t) }
  override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { touch(t) }
  override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {}
  override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) {}
}
/// The index of one list.
final class _ApxListIndex {
  private var view: _ApxSectionIndex?
  private struct Weak { weak var section: _ApxRowSection? }
  func update(_ rows: _ApxListRows, _ ui: UIScrollView) {
    let e = rows.context.environment
    var all: [(String, _ApxRowSection)] = []
    if e.sectionIndexVisibility != .hidden { for s in rows.reader.sections { if let t = s.node?.context.environment.sectionIndexLabel, let e = s.node?.context.environment { all.append((t.string(e), s)) } } }
    if all.isEmpty { view?.removeFromSuperview(); view = nil; return }
    let v = view ?? { let v = _ApxSectionIndex(); ui.addSubview(v); view = v; return v }()
    v.show(all.map(\.0), e.tintStyle.box.fill(e, 0).uiColor)
    // The view keeps this: a section that went is not kept with it.
    let there = all.map { Weak(section: $0.1) }
    v.picked = { [weak rows] i in
      guard let rows, rows.isAlive, let f = rows.frame, i < there.count, let s = there[i].section else { return }
      // The section stands at the top, or as near to it as the end of the list lets it.
      rows.list.go(.rect(CGRect(x: 0, y: f.minY + s.start, width: 1, height: 1)), .top, Transaction())
    }
    place(ui, e.layoutDirection == .rightToLeft)
  }
  func place(_ ui: UIScrollView, _ isTurned: Bool) {
    guard let view else { return }
    let i = ui.adjustedContentInset, b = ui.bounds, w: CGFloat = 16
    view.frame = CGRect(x: isTurned ? b.minX : b.maxX - w, y: b.minY + i.top, width: w, height: max(0, b.height - i.top - i.bottom))
    ui.bringSubviewToFront(view)
  }
}
#endif

// Views of an app that have the focus, and the places in which it begins: `focusable`, `focusScope`, `prefersDefaultFocus`, `resetFocus`.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: A view that has the focus

/// It takes no text, so no keyboard comes.
final class _ApxFocusView: _ApxBox {
  weak var node: _ApxFocusWrapper?
  var isOn = false
  override var canBecomeFirstResponder: Bool { isOn && !(node?.isAroundField ?? false) }
  override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { node?.arrived() } }
  override func becomeFirstResponder() -> Bool { let had = isFirstResponder, ok = super.becomeFirstResponder(); if ok && !had { if let node { node.link?.changed(true, node) } }; return ok }
  override func resignFirstResponder() -> Bool { let had = isFirstResponder, ok = super.resignFirstResponder(); if ok && had { if let node { node.link?.changed(false, node) } }; return ok }
  /// What is drawn in it takes no touches of its own as a rule, so it takes them itself.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if let deeper = super.hitTest(point, with: event) { return deeper }
    return taps && isOn && !isHidden && alpha >= 0.01 && isUserInteractionEnabled && subviews.contains { _apxDraws($0, at: convert(point, to: $0)) } ? self : nil
  }
  var taps = false
  @objc fileprivate func touched() { if isOn && !isFirstResponder { _ = (node?.field?.responder ?? self).becomeFirstResponder() } }
}
final class _ApxFocusWrapper: _ApxWrapper, _ApxFocusable {
  let ui = _ApxFocusView()
  var link: _ApxFocusLink?
  private var tap: UITapGestureRecognizer?
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); ui.node = self }
  override var view: _ApxView? { ui }
  var responder: UIResponder { ui }
  /// The field that is all that there is in it, below modifiers.
  var field: _ApxFieldNode? {
    var n: _ApxNode? = inside
    while let x = n { if let f = x as? _ApxFieldNode { return f }; n = (x as? _ApxWrapper)?.inside ?? x.alone }
    return nil
  }
  var isAroundField: Bool { field != nil }
  func arrived() { if ui.isOn { link?.take(self) } }
  func tune(_ m: _ApxFocusTaker) {
    let e = context.environment
    if link !== e.focusLink { link?.drop(self); link = e.focusLink }
    ui.isOn = m.isOn && e.isEnabled
    if !ui.isOn { if ui.isFirstResponder { _ = ui.resignFirstResponder() }; link?.drop(self) } else if ui.window != nil { arrived() }
    // Documented for `edit`: a click gives it the focus.
    if m.taps && tap == nil { let t = UITapGestureRecognizer(target: ui, action: #selector(_ApxFocusView.touched)); t.cancelsTouchesInView = false; ui.addGestureRecognizer(t); tap = t }
    ui.taps = m.taps; tap?.isEnabled = m.taps && ui.isOn
  }
  override func end() { if isAlive { if ui.isFirstResponder { _ = ui.resignFirstResponder() }; link?.drop(self); ui.node = nil }; super.end() }
}
struct _ApxFocusTaker: ViewModifier {
  typealias Body = Never
  let isOn: Bool, taps: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxFocusWrapper>.make(m, c, old, cx, new: { _ApxFocusWrapper($0, $1) }, tune: { $0.tune($1) })
  }
}
extension EnvironmentValues {
  private enum Has {}
  /// Whether the `focusable` view around has the focus; nil: there is none.
  var focusHere: Bool? { get { self[_ApxKey(Has.self, nil)] } set { self[_ApxKey(Has.self, nil)] = newValue } }
}
private struct _ApxFocusableModifier: ViewModifier {
  let isOn: Bool, taps: Bool
  @FocusState private var has: Bool
  func body(content: Content) -> some View { content.environment(\.focusHere, has).modifier(_ApxFocusTaker(isOn: isOn, taps: taps)).focused($has) }
}
extension View {
  /// UNDOCUMENTED: how a finger gives it the focus. Only what an app says to be for editing takes it by a tap here; `focused`, a default and `resetFocus` give it too.
  nonisolated public func focusable(_ isFocusable: Bool = true) -> some View { modifier(_ApxFocusableModifier(isOn: isFocusable, taps: false)) }
  nonisolated public func focusable(_ isFocusable: Bool = true, interactions: FocusInteractions) -> some View {
    modifier(_ApxFocusableModifier(isOn: isFocusable, taps: isFocusable && interactions.contains(.edit) && interactions != .automatic))
  }
}

// MARK: Where the focus begins

/// Documented for a Mac, a television and a watch, not for a phone.
final class _ApxScopeLink: _ApxFocusLink {
  var id: Namespace.ID?
  private struct Weak { weak var link: _ApxPreferLink? }
  private var wishes: [Weak] = [], waits = true
  weak var host: _ApxHost?
  nonisolated(unsafe) static let all = NSHashTable<_ApxScopeLink>.weakObjects()
  override init(_ o: _ApxFocusLink?) { super.init(o); Self.all.add(self) }
  func add(_ l: _ApxPreferLink) { if !wishes.contains(where: { $0.link === l }) { wishes.append(Weak(link: l)) } }
  /// The first time that something in it can have the focus: unless something has it already.
  override func came() {
    if !waits { return }
    waits = false
    host?.after(.presentation) { [weak self] in
      guard let self, let f = self.field, f.isAlive, let v = f.responder as? UIView, _apxFirstResponder(in: v.window) == nil, self.wish != nil else { return }
      self.reset()
    }
  }
  private var wish: _ApxFocusable? { wishes.lazy.compactMap(\.link).first { $0.prefers && $0.field?.isAlive ?? false }?.field }
  /// To the view that is preferred, else to the first one.
  func reset() { if let f = wish ?? field, f.isAlive { _ = f.responder.becomeFirstResponder() } }
}
func _apxFirstResponder(in v: UIView?) -> UIView? { guard let v else { return nil }; return v.isFirstResponder ? v : v.subviews.lazy.compactMap { _apxFirstResponder(in: $0) }.first }
final class _ApxPreferLink: _ApxFocusLink {
  var prefers = false, id: Namespace.ID?
  func tell() { var l = outer; while let x = l { if let s = x as? _ApxScopeLink, s.id == id { s.add(self); return }; l = x.outer } }
  override func came() { tell() }
}
private struct _ApxScopeModifier: ViewModifier {
  typealias Body = Never
  let id: Namespace.ID
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxFocusLinkNode.make(c, old, cx, { _ApxScopeLink($0) }) { $0.id = m.id; $0.host = cx.host } }
}
private struct _ApxPreferModifier: ViewModifier {
  typealias Body = Never
  let prefers: Bool, id: Namespace.ID
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxFocusLinkNode.make(c, old, cx, { _ApxPreferLink($0) }) { $0.id = m.id; $0.prefers = m.prefers; $0.tell() } }
}
public struct ResetFocusAction {
  public func callAsFunction(in namespace: Namespace.ID) { for s in _ApxScopeLink.all.allObjects where s.id == namespace { s.reset() } }
}
extension EnvironmentValues { public var resetFocus: ResetFocusAction { ResetFocusAction() } }
extension View {
  nonisolated public func focusScope(_ namespace: Namespace.ID) -> some View { modifier(_ApxScopeModifier(id: namespace)) }
  nonisolated public func prefersDefaultFocus(_ prefersDefaultFocus: Bool = true, in namespace: Namespace.ID) -> some View { modifier(_ApxPreferModifier(prefers: prefersDefaultFocus, id: namespace)) }
  /// It guides the focus that a remote or arrow keys move, and nothing moves it so here: the views stay as they are.
  nonisolated public func focusSection() -> some View { self }
}
#endif

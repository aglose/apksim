// Alerts and dialogs. Their buttons and fields are views of the app's in a tree that is nowhere on the screen: UIKit's alert shows what they say.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

struct _ApxAlertModifier: ViewModifier {
  typealias Body = Never
  var isDialog = false, title: Text, showsTitle = true, message: AnyView? = nil, text: Text? = nil, actions: AnyView? = nil, buttons: [Alert.Button]? = nil
  /// False: not asked for, or without the value that it is about.
  var isPresented: Bool, id: AnyHashable? = nil, ended: () -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAlertNode ?? _ApxAlertNode(cx)
    n.context = cx; n.modifier = m
    n.only(c, cx)
    if m.isPresented || n.isBusy { cx.host.after(.presentation) { [weak n] in if let n, n.isAlive { n.set() } } }
    return n
  }
}
/// Views that are read and never shown.
final class _ApxHiddenTree {
  private let nowhere = UIView(), host: _ApxHost
  var root: _ApxNode? { host.root }
  init(_ n: _ApxNode, _ updated: @escaping () -> Void) {
    host = _ApxHost(nowhere, _ApxUIKit.shared, bounds: { .zero })
    host.owner = n; host.controller = n.context.host.controller; host.updated = updated
  }
  func show(_ v: AnyView, _ e: EnvironmentValues) { host.set(v, e) }
  var fields: [UITextField] { var all: [UITextField] = []; host.visit { if let f = $0.view as? UITextField { all.append(f) } }; return all }
  func end() { host.updated = nil; host.end() }
}
final class _ApxAlertNode: _ApxNode {
  var modifier: _ApxAlertModifier!
  private var alert: UIAlertController?, tree: _ApxHiddenTree?, id: AnyHashable?, isAsked = false, isLeaving = false, fields: [(shown: UITextField, own: UITextField)] = [], shown: [UIAlertAction] = []
  /// The field that had the keyboard: it gets it back.
  private weak var typing: UIView?
  var isBusy: Bool { alert != nil || isAsked }

  func set() {
    if isLeaving { return }
    if let alert {
      if modifier.isPresented && modifier.id == id { if let a = modifier.actions { tree?.show(a, context.environment) }; texts(alert); return }
      isLeaving = true
      // Its screen may have been taken away under it: then nobody would say that it is gone, and no other could come.
      if let by = alert.presentingViewController { by.dismiss(animated: true) { [weak self] in self?.gone() } } else { gone() }
      return
    }
    if !modifier.isPresented { isAsked = false; _ApxPresenter.forget(self); return }
    if isAsked { return }
    isAsked = true
    _ApxPresenter.present(from: self) { [weak self] in self?.present(on: $0) }
  }
  private func texts(_ a: UIAlertController) {
    let e = context.environment, t = modifier.title.string(e), title = modifier.showsTitle && !t.isEmpty ? t : nil
    if a.title != title { a.title = title }
    var m = modifier.text?.string(e)
    if let v = modifier.message { let h = _ApxHiddenTree(self) {}; h.show(v, e); m = h.root.map { _apxTitles($0).joined(separator: "\n") }; h.end() }
    if a.message != m && !(m ?? "").isEmpty { a.message = m }
  }
  private func present(on c: UIViewController) {
    isAsked = false
    guard isAlive, modifier.isPresented else { return }
    let a = UIAlertController(title: nil, message: nil, preferredStyle: modifier.isDialog ? .actionSheet : .alert)
    alert = a; id = modifier.id; isLeaving = false
    texts(a)
    var all: [_ApxAction] = []
    if let b = modifier.buttons {
      all = b.map { b in _ApxAction(title: b.label?.string(context.environment) ?? "Cancel", isDestructive: b.role?.kind == .destructive, isCancel: b.role?.kind == .cancel, run: b.action) }
    } else if let v = modifier.actions {
      let t = _ApxHiddenTree(self) { [weak self] in self?.updated() }
      tree = t
      t.show(v, context.environment)
      all = t.root.map(_apxActions) ?? []
      if !modifier.isDialog { for f in t.fields { add(f, a) } }
    }
    // As documented: without a button one that closes it, and a dialog always has one to leave by.
    if all.isEmpty && !modifier.isDialog { all = [_ApxAction(title: "OK")] }
    if modifier.isDialog && !all.contains(where: \.isCancel) { all.append(_ApxAction(title: "Cancel", isCancel: true)) }
    var hasCancel = false
    shown = all.enumerated().map { i, x in
      let style: UIAlertAction.Style = x.isCancel && !hasCancel ? .cancel : x.isDestructive ? .destructive : .default
      if x.isCancel { hasCancel = true }
      let u = UIAlertAction(title: x.title, style: style) { [weak self] _ in
        // The tree of now: its closures see what was typed since.
        let now = self?.tree?.root.map(_apxActions) ?? []
        let run = i < now.count ? now[i].run : x.run
        self?.gone(byUser: true) { run() }
      }
      u.isEnabled = x.isEnabled
      a.addAction(u); return u
    }
    if let p = a.popoverPresentationController { let (v, r) = _apxPlace(self); p.sourceView = v; p.sourceRect = r }
    typing = context.host.container?.window.flatMap(_apxFocused)
    c.present(a, animated: true)
  }
  private func add(_ f: UITextField, _ a: UIAlertController) {
    a.addTextField { [weak self] t in
      t.placeholder = f.placeholder ?? f.attributedPlaceholder?.string; t.text = f.text; t.isSecureTextEntry = f.isSecureTextEntry; t.keyboardType = f.keyboardType
      t.autocapitalizationType = f.autocapitalizationType; t.autocorrectionType = f.autocorrectionType; t.textContentType = f.textContentType; t.returnKeyType = f.returnKeyType
      t.addAction(UIAction { [weak t] _ in f.text = t?.text; f.sendActions(for: .editingChanged) }, for: .editingChanged)
      self?.fields.append((t, f))
    }
  }
  /// The hidden tree changed: a field got another text, a button may be pressed now.
  private func updated() {
    for (t, f) in fields where t.text != f.text { t.text = f.text }
    guard let now = tree?.root.map(_apxActions) else { return }
    for (u, x) in zip(shown, now) where u.isEnabled != x.isEnabled { u.isEnabled = x.isEnabled }
  }
  /// UNDOCUMENTED: the binding is false before the action of the button runs, so that the action can ask for another alert.
  private func gone(byUser: Bool = false, _ run: () -> Void = {}) {
    if alert == nil { return }
    let t = tree
    alert = nil; tree = nil; isLeaving = false; fields = []; shown = []
    if byUser && isAlive && modifier.isPresented { modifier.ended() }
    run()
    if isAlive, let typing, let w = typing.window, _apxFocused(in: w) == nil { typing.becomeFirstResponder() }
    typing = nil
    t?.end()
    _ApxPresenter.next()
    if isAlive && !byUser && modifier.isPresented { set() }
  }
  override func end() {
    if isAlive { _ApxPresenter.forget(self); if let alert { alert.presentingViewController?.dismiss(animated: true) { _ApxPresenter.next() } }; tree?.end(); tree = nil; alert = nil }
    super.end()
  }
}
private func _apxFocused(in v: UIView) -> UIView? { v.isFirstResponder ? v : v.subviews.lazy.compactMap(_apxFocused).first }
/// The texts below a node, one for each.
private func _apxTitles(_ n: _ApxNode) -> [String] { n is _ApxTextNode ? [_apxTitle(n)] : n.children.flatMap(_apxTitles).filter { !$0.isEmpty } }

// MARK: Alert

extension View {
  nonisolated private func _apxAlert(_ title: Text, _ isPresented: Binding<Bool>, _ actions: AnyView?, _ message: AnyView? = nil) -> ModifiedContent<Self, _ApxAlertModifier> {
    modifier(_ApxAlertModifier(title: title, message: message, actions: actions ?? AnyView(EmptyView()), isPresented: isPresented.wrappedValue && actions != nil, ended: { isPresented.wrappedValue = false }))
  }
  nonisolated public func alert<A: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { _apxAlert(Text(titleKey), isPresented, AnyView(actions())) }
  @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { _apxAlert(Text(title), isPresented, AnyView(actions())) }
  nonisolated public func alert<A: View>(_ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { _apxAlert(title, isPresented, AnyView(actions())) }
  nonisolated public func alert<A: View, M: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _apxAlert(Text(titleKey), isPresented, AnyView(actions()), AnyView(message())) }
  @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _apxAlert(Text(title), isPresented, AnyView(actions()), AnyView(message())) }
  nonisolated public func alert<A: View, M: View>(_ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _apxAlert(title, isPresented, AnyView(actions()), AnyView(message())) }
  // With a value: as documented nothing is shown while there is none.
  nonisolated public func alert<A: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { _apxAlert(Text(titleKey), isPresented, data.map { AnyView(actions($0)) }) }
  @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View, T>(_ title: S, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { _apxAlert(Text(title), isPresented, data.map { AnyView(actions($0)) }) }
  nonisolated public func alert<A: View, T>(_ title: Text, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { _apxAlert(title, isPresented, data.map { AnyView(actions($0)) }) }
  nonisolated public func alert<A: View, M: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View {
    _apxAlert(Text(titleKey), isPresented, data.map { AnyView(actions($0)) }, data.map { AnyView(message($0)) })
  }
  @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View {
    _apxAlert(Text(title), isPresented, data.map { AnyView(actions($0)) }, data.map { AnyView(message($0)) })
  }
  nonisolated public func alert<A: View, M: View, T>(_ title: Text, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View {
    _apxAlert(title, isPresented, data.map { AnyView(actions($0)) }, data.map { AnyView(message($0)) })
  }
  /// UNDOCUMENTED: an error that says nothing about itself is shown all the same, with what `localizedDescription` makes of it.
  nonisolated public func alert<E: LocalizedError, A: View>(isPresented: Binding<Bool>, error: E?, @ViewBuilder actions: () -> A) -> some View {
    _apxAlert(Text(verbatim: error.map { $0.errorDescription ?? $0.localizedDescription } ?? ""), isPresented, error == nil ? nil : AnyView(actions()))
  }
  nonisolated public func alert<E: LocalizedError, A: View, M: View>(isPresented: Binding<Bool>, error: E?, @ViewBuilder actions: (E) -> A, @ViewBuilder message: (E) -> M) -> some View {
    _apxAlert(Text(verbatim: error.map { $0.errorDescription ?? $0.localizedDescription } ?? ""), isPresented, error.map { AnyView(actions($0)) }, error.map { AnyView(message($0)) })
  }

  // The older forms.
  nonisolated public func alert(isPresented: Binding<Bool>, content: () -> Alert) -> some View {
    let a = isPresented.wrappedValue ? content() : nil
    return modifier(_ApxAlertModifier(title: a?.title ?? Text(verbatim: ""), text: a?.message, buttons: a?.buttons, isPresented: a != nil, ended: { isPresented.wrappedValue = false }))
  }
  nonisolated public func alert<I: Identifiable>(item: Binding<I?>, content: (I) -> Alert) -> some View {
    let i = item.wrappedValue, a = i.map(content)
    return modifier(_ApxAlertModifier(title: a?.title ?? Text(verbatim: ""), text: a?.message, buttons: a?.buttons, isPresented: a != nil, id: i.map { AnyHashable($0.id) }, ended: { item.wrappedValue = nil }))
  }
  nonisolated public func actionSheet(isPresented: Binding<Bool>, content: () -> ActionSheet) -> some View {
    let a = isPresented.wrappedValue ? content() : nil
    return modifier(_ApxAlertModifier(isDialog: true, title: a?.title ?? Text(verbatim: ""), text: a?.message, buttons: a?.buttons, isPresented: a != nil, ended: { isPresented.wrappedValue = false }))
  }
  nonisolated public func actionSheet<I: Identifiable>(item: Binding<I?>, content: (I) -> ActionSheet) -> some View {
    let i = item.wrappedValue, a = i.map(content)
    return modifier(_ApxAlertModifier(isDialog: true, title: a?.title ?? Text(verbatim: ""), text: a?.message, buttons: a?.buttons, isPresented: a != nil, id: i.map { AnyHashable($0.id) }, ended: { item.wrappedValue = nil }))
  }

  // MARK: Dialogs

  /// UNDOCUMENTED: a phone shows the title only when the app says so.
  nonisolated private func _apxDialog(_ title: Text, _ isPresented: Binding<Bool>, _ v: Visibility, _ actions: AnyView?, _ message: AnyView? = nil) -> ModifiedContent<Self, _ApxAlertModifier> {
    modifier(_ApxAlertModifier(isDialog: true, title: title, showsTitle: v == .visible, message: message, actions: actions ?? AnyView(EmptyView()), isPresented: isPresented.wrappedValue && actions != nil, ended: { isPresented.wrappedValue = false }))
  }
  nonisolated public func confirmationDialog<A: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A) -> some View { _apxDialog(Text(titleKey), isPresented, titleVisibility, AnyView(actions())) }
  @_disfavoredOverload nonisolated public func confirmationDialog<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A) -> some View { _apxDialog(Text(title), isPresented, titleVisibility, AnyView(actions())) }
  nonisolated public func confirmationDialog<A: View>(_ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A) -> some View { _apxDialog(title, isPresented, titleVisibility, AnyView(actions())) }
  nonisolated public func confirmationDialog<A: View, M: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
    _apxDialog(Text(titleKey), isPresented, titleVisibility, AnyView(actions()), AnyView(message()))
  }
  @_disfavoredOverload nonisolated public func confirmationDialog<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
    _apxDialog(Text(title), isPresented, titleVisibility, AnyView(actions()), AnyView(message()))
  }
  nonisolated public func confirmationDialog<A: View, M: View>(_ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
    _apxDialog(title, isPresented, titleVisibility, AnyView(actions()), AnyView(message()))
  }
  nonisolated public func confirmationDialog<A: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { _apxDialog(Text(titleKey), isPresented, titleVisibility, data.map { AnyView(actions($0)) }) }
  @_disfavoredOverload nonisolated public func confirmationDialog<S: StringProtocol, A: View, T>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A) -> some View { _apxDialog(Text(title), isPresented, titleVisibility, data.map { AnyView(actions($0)) }) }
  nonisolated public func confirmationDialog<A: View, M: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View {
    _apxDialog(Text(titleKey), isPresented, titleVisibility, data.map { AnyView(actions($0)) }, data.map { AnyView(message($0)) })
  }
  @_disfavoredOverload nonisolated public func confirmationDialog<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View {
    _apxDialog(Text(title), isPresented, titleVisibility, data.map { AnyView(actions($0)) }, data.map { AnyView(message($0)) })
  }
}

public struct Alert {
  public struct Button {
    let role: ButtonRole?, label: Text?, action: () -> Void
    public static func `default`(_ label: Text, action: (() -> Void)? = {}) -> Alert.Button { Alert.Button(role: nil, label: label, action: action ?? {}) }
    public static func cancel(_ label: Text, action: (() -> Void)? = {}) -> Alert.Button { Alert.Button(role: .cancel, label: label, action: action ?? {}) }
    public static func cancel(_ action: (() -> Void)? = {}) -> Alert.Button { Alert.Button(role: .cancel, label: nil, action: action ?? {}) }
    public static func destructive(_ label: Text, action: (() -> Void)? = {}) -> Alert.Button { Alert.Button(role: .destructive, label: label, action: action ?? {}) }
  }
  let title: Text, message: Text?, buttons: [Button]
  public init(title: Text, message: Text? = nil, dismissButton: Button? = nil) { self.title = title; self.message = message; buttons = [dismissButton ?? .default(Text("OK"))] }
  public init(title: Text, message: Text? = nil, primaryButton: Button, secondaryButton: Button) { self.title = title; self.message = message; buttons = [primaryButton, secondaryButton] }
}
public struct ActionSheet {
  public typealias Button = Alert.Button
  let title: Text, message: Text?, buttons: [Button]
  public init(title: Text, message: Text? = nil, buttons: [Button] = [.cancel()]) { self.title = title; self.message = message; self.buttons = buttons }
}
#endif

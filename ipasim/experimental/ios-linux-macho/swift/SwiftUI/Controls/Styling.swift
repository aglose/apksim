// What the controls share: a style in the environment without its type, the parts of a style's configuration, the row of a label and a
// control, and the keys of the environment that controls look at.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// A part of a style's configuration: a view that somebody else made.
public protocol _ApxGiven: View where Body == Never { var _apx: AnyView { get } }
extension _ApxGiven { public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v._apx, old, cx) } }

// MARK: Styles

/// The style of the controls whose configuration is a `C`. In a style's body the one around it counts.
class _ApxStyling<C> {
  var outer: _ApxStyling?
  func body(_ c: C, _ n: _ApxNode) -> AnyView { fatalError() }
}
final class _ApxStylingOf<S, C>: _ApxStyling<C> {
  let style: S, make: (S, C) -> AnyView
  init(_ s: S, _ m: @escaping (S, C) -> AnyView) { style = s; make = m }
  override func body(_ c: C, _ n: _ApxNode) -> AnyView { var s = style; _apxAttachProperties(of: &s, n); return make(s, c) }
}
extension EnvironmentValues {
  subscript<C>(styling c: C.Type) -> _ApxStyling<C>? {
    get { self[_ApxKey(_ApxStyling<C>.self, nil)] }
    set { self[_ApxKey(_ApxStyling<C>.self, nil)] = newValue }
  }
}
struct _ApxStyleModifier<S, C>: ViewModifier {
  typealias Body = Never
  let style: S, make: (S, C) -> AnyView
  static func _apxNode<V: View>(_ m: Self, _ v: V, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, v, old, cx) { let s = _ApxStylingOf(m.style, m.make); s.outer = $0[styling: C.self]; $0[styling: C.self] = s }
  }
}
/// A control as data; what it looks like is its style's.
struct _ApxStyledControl<C>: View {
  typealias Body = Never
  let configuration: C, standard: (C) -> AnyView, action: ((_ApxNode) -> _ApxAction)?
  init(_ c: C, action: ((_ApxNode) -> _ApxAction)? = nil, standard: @escaping (C) -> AnyView) { configuration = c; self.action = action; self.standard = standard }
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxStyledControlNode<C> ?? (v.action == nil ? _ApxStyledControlNode(v, cx) : _ApxStyledActionNode(v, cx))
    n.value = v; n.context = cx; n.isWaiting = false; n.update(); return n
  }
}
class _ApxStyledControlNode<C>: _ApxNode {
  var value: _ApxStyledControl<C>
  init(_ v: _ApxStyledControl<C>, _ cx: _ApxContext) { value = v; super.init(cx) }
  override func update() {
    let s = context.environment[styling: C.self], c = value.configuration
    var cx = context
    cx.environment = inner(s)
    only(_apxTracking(self) { s?.body(c, self) ?? value.standard(c) }, cx)
  }
  // The same object for the same environment, so that an unchanged label is skipped.
  private var from: _ApxEnvironmentEntry?, made: EnvironmentValues?, wasRow = false
  private func inner(_ s: _ApxStyling<C>?) -> EnvironmentValues {
    let row = context.rowsOnDemand && context.environment.listLook != nil
    if let made, from === context.environment.head, wasRow == row { return made }
    var e = context.environment
    if let s { e[styling: C.self] = s.outer }
    e.isRow = row
    from = context.environment.head; made = e; wasRow = row; return e
  }
}
final class _ApxStyledActionNode<C>: _ApxStyledControlNode<C>, _ApxActionNode { var action: _ApxAction { value.action!(self) } }

// MARK: Labels

/// The label of a control: with `labelsHidden` it is not shown, but still names the control.
struct _ApxControlLabel<L: View>: View {
  typealias Body = Never
  let label: L, isHidden: Bool
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxControlLabelNode ?? _ApxControlLabelNode(cx)
    n.context = cx
    if n.isLabelHidden != v.isHidden { n.isLabelHidden = v.isHidden; n.sizeChanged(); n.viewsChanged() }
    n.only(v.label, cx.inside); return n
  }
}
final class _ApxControlLabelNode: _ApxNode {
  var isLabelHidden = false
  override var elements: [_ApxNode] { isLabelHidden ? [] : super.elements }
  override var drawn: [_ApxNode] { isLabelHidden ? [] : super.drawn }
}

/// A label, room, and the control at the far end. The whole of it is one thing to a screen reader, which acts on the control.
struct _ApxControlRow<L: View, C: View>: View {
  let label: L, control: C
  @Environment(\.labelsAreHidden) private var isHidden
  init(_ l: L, @ViewBuilder control: () -> C) { label = l; self.control = control() }
  var body: some View {
    HStack(spacing: 8) {
      _ApxControlLabel(label: label, isHidden: isHidden)
      if !isHidden { Spacer(minLength: 0) }
      control
    }.modifier(_ApxNamedControl())
  }
}
/// Gives what is inside the name of the label in it.
struct _ApxNamedControl: ViewModifier {
  typealias Body = Never
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxNamedControlWrapper>.make(m, c, old, cx, new: { _ApxNamedControlWrapper($0, $1) }, tune: { _, _ in })
  }
}
final class _ApxNamedControlWrapper: _ApxWrapper {
  private let row = _ApxControlRowView()
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); row.node = self }
  override var view: _ApxView? { row }
}
final class _ApxControlRowView: UIView {
  weak var node: _ApxNamedControlWrapper?
  private func first<N>(_ n: _ApxNode, _ t: N.Type) -> N? { if let n = n as? N { return n }; for c in n.children { if let r = first(c, t) { return r } }; return nil }
  override var accessibilityLabel: String? {
    get { super.accessibilityLabel ?? node.flatMap { first($0.inside, _ApxControlLabelNode.self) }.map(_apxTitle) }
    set { super.accessibilityLabel = newValue }
  }
  private func control(_ v: UIView) -> UIControl? { if let c = v as? UIControl { return c }; for s in v.subviews.reversed() { if let c = control(s) { return c } }; return nil }
  override var accessibilityActivationPoint: CGPoint {
    get { control(self).map { let f = $0.accessibilityFrame; return CGPoint(x: f.midX, y: f.midY) } ?? super.accessibilityActivationPoint }
    set { super.accessibilityActivationPoint = newValue }
  }
}
extension View {
  nonisolated public func labelsVisibility(_ visibility: Visibility) -> some View { environment(\.labelsAreHidden, visibility == .hidden) }
  nonisolated public func labelsHidden() -> some View { environment(\.labelsAreHidden, true) }
}

// MARK: Controls of UIKit

/// A UIControl that shows a value of a binding. It has the value for itself while a finger is on it; `sync` gives it the binding's again
/// once the screen is right, as an app may have refused the new one.
class _ApxValueNode<U: UIView>: _ApxLeaf<U> {
  func sync() {}
  final func syncLater() { after(.change) { [weak self] in if let self, self.isAlive { self.sync() } } }
}
/// For a target of UIControl.
final class _ApxControlTarget: NSObject {
  let run: () -> Void
  init(_ f: @escaping () -> Void) { run = f }
  @objc func fire() { run() }
}
extension _ApxNode {
  /// Kept as long as the node.
  func on(_ c: UIControl, _ e: UIControl.Event, _ slot: Int, _ f: @escaping () -> Void) {
    let t = _ApxControlTarget(f)
    slots[slot] = t; c.addTarget(t, action: #selector(_ApxControlTarget.fire), for: e)
  }
}
extension Binding {
  /// As `wrappedValue =`, in a transaction with the animation of the binding.
  func write(_ v: Value) { wrappedValue = v }
}

// MARK: Keys

extension EnvironmentValues {
  private enum LabelsHidden {}
  private enum Row {}
  private enum Size {}
  private enum BorderShape {}
  private enum Repeat {}
  private enum Sizing {}
  public var labelsVisibility: Visibility { get { labelsAreHidden ? .hidden : .automatic } set { labelsAreHidden = newValue == .hidden } }
  var labelsAreHidden: Bool { get { self[_ApxKey(LabelsHidden.self, false)] } set { self[_ApxKey(LabelsHidden.self, false)] = newValue } }
  /// In the body of a control: it stands by itself in a list or a form.
  var isRow: Bool { get { self[_ApxKey(Row.self, false)] } set { self[_ApxKey(Row.self, false)] = newValue } }
  public var controlSize: ControlSize { get { self[_ApxKey(Size.self, .regular)] } set { self[_ApxKey(Size.self, .regular)] = newValue } }
  public var _buttonBorderShape: ButtonBorderShape { get { self[_ApxKey(BorderShape.self, .automatic)] } set { self[_ApxKey(BorderShape.self, .automatic)] = newValue } }
  public var buttonRepeatBehavior: ButtonRepeatBehavior { get { self[_ApxKey(Repeat.self, .automatic)] } set { self[_ApxKey(Repeat.self, .automatic)] = newValue } }
  var buttonSizing: ButtonSizing { get { self[_ApxKey(Sizing.self, .automatic)] } set { self[_ApxKey(Sizing.self, .automatic)] = newValue } }
  /// The style that a control with one color shows its state in.
  var tintColorNow: UIColor { tintStyle.box.fill(self, 0).uiColor }
}
extension View {
  nonisolated public func controlSize(_ controlSize: ControlSize) -> some View { environment(\.controlSize, controlSize) }
  nonisolated public func buttonBorderShape(_ shape: ButtonBorderShape) -> some View { environment(\._buttonBorderShape, shape) }
  nonisolated public func buttonRepeatBehavior(_ behavior: ButtonRepeatBehavior) -> some View { environment(\.buttonRepeatBehavior, behavior) }
  nonisolated public func buttonSizing(_ sizing: ButtonSizing) -> some View { environment(\.buttonSizing, sizing) }
}
public struct ButtonBorderShape: Equatable, Sendable {
  enum Kind: Equatable { case automatic, capsule, circle, rounded(CGFloat?) }
  let kind: Kind
  public static var automatic: ButtonBorderShape { ButtonBorderShape(kind: .automatic) }
  public static var capsule: ButtonBorderShape { ButtonBorderShape(kind: .capsule) }
  public static var circle: ButtonBorderShape { ButtonBorderShape(kind: .circle) }
  public static var roundedRectangle: ButtonBorderShape { ButtonBorderShape(kind: .rounded(nil)) }
  public static func roundedRectangle(radius: CGFloat) -> ButtonBorderShape { ButtonBorderShape(kind: .rounded(radius)) }
}
public struct ButtonRepeatBehavior: Hashable, Sendable {
  let kind: Int
  public static var automatic: ButtonRepeatBehavior { ButtonRepeatBehavior(kind: 0) }
  public static var enabled: ButtonRepeatBehavior { ButtonRepeatBehavior(kind: 1) }
  public static var disabled: ButtonRepeatBehavior { ButtonRepeatBehavior(kind: 2) }
}
public struct ButtonSizing: Hashable, Sendable {
  let kind: Int
  public static var automatic: ButtonSizing { ButtonSizing(kind: 0) }
  public static var flexible: ButtonSizing { ButtonSizing(kind: 1) }
  public static var fitted: ButtonSizing { ButtonSizing(kind: 2) }
}
#endif

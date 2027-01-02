// Button, its styles and `disabled`.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

public struct ButtonRole: Equatable, Sendable {
  enum Kind { case destructive, cancel, close, confirm }
  let kind: Kind
  public static let destructive = ButtonRole(kind: .destructive)
  public static let cancel = ButtonRole(kind: .cancel)
  @available(iOS 26, *) public static let close = ButtonRole(kind: .close)
  @available(iOS 26, *) public static let confirm = ButtonRole(kind: .confirm)
}
/// Turns off all that is inside; what is inside cannot turn itself on again.
extension View {
  @inlinable nonisolated public func disabled(_ disabled: Bool) -> some View {
    modifier(_EnvironmentKeyTransformModifier(keyPath: \.isEnabled, transform: { $0 = $0 && !disabled }))
  }
}

public struct Button<Label: View>: View {
  public typealias Body = Never
  let role: ButtonRole?, action: () -> Void, label: Label
  nonisolated public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) { role = nil; self.action = action; self.label = label() }
  nonisolated public init(role: ButtonRole?, action: @escaping () -> Void, @ViewBuilder label: () -> Label) { self.role = role; self.action = action; self.label = label() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxStyledButtonNode ?? _ApxStyledButtonNode(cx)
    n.context = cx
    n.show(PrimitiveButtonStyleConfiguration(role: v.role, label: .init(AnyView(v.label)), action: v.action))
    return n
  }
}
extension Button where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, action: @escaping () -> Void) { self.init(action: action) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, action: @escaping () -> Void) { self.init(action: action) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) { self.init(role: role, action: action) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, role: ButtonRole?, action: @escaping () -> Void) { self.init(role: role, action: action) { Text(title) } }
}
extension Button where Label == SwiftUI.Label<Text, Image> {
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) { self.init(action: action) { SwiftUI.Label(titleKey, systemImage: systemImage) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, role: ButtonRole?, action: @escaping () -> Void) { self.init(role: role, action: action) { SwiftUI.Label(titleKey, systemImage: systemImage) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, action: @escaping () -> Void) { self.init(action: action) { SwiftUI.Label(title, systemImage: systemImage) } }
}
extension Button where Label == PrimitiveButtonStyleConfiguration.Label {
  /// In the body of a style: the button itself, in the style around it.
  nonisolated public init(_ configuration: PrimitiveButtonStyleConfiguration) { role = configuration.role; action = configuration.action; label = configuration.label }
}
/// What a button shows whose role says it: "Cancel", "Close".
public struct DefaultButtonLabel: View { let role: ButtonRole; public var body: some View { Text(LocalizedStringKey(role.name)) } }
extension ButtonRole { var name: String { switch kind { case .destructive: return "Delete"; case .cancel: return "Cancel"; case .close: return "Close"; case .confirm: return "Done" } } }
extension Button where Label == DefaultButtonLabel {
  @available(iOS 26, *) nonisolated public init(role: ButtonRole, action: @escaping () -> Void) { self.init(role: role, action: action) { DefaultButtonLabel(role: role) } }
}

// MARK: Styles

/// Content of a style's configuration: a view that somebody else made.
public struct PrimitiveButtonStyleConfiguration {
  public struct Label: View { public typealias Body = Never; let view: AnyView; init(_ v: AnyView) { view = v }
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v.view, old, cx) } }
  public let role: ButtonRole?
  public let label: Label
  let action: () -> Void
  init(role: ButtonRole?, label: Label, action: @escaping () -> Void) { self.role = role; self.label = label; self.action = action }
  public func trigger() { action() }
}
public struct ButtonStyleConfiguration {
  public struct Label: View { public typealias Body = Never; let view: AnyView; init(_ v: AnyView) { view = v }
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v.view, old, cx) } }
  public let role: ButtonRole?
  public let label: Label
  public let isPressed: Bool
}
@MainActor @preconcurrency public protocol PrimitiveButtonStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Configuration) -> Body
  typealias Configuration = PrimitiveButtonStyleConfiguration
}
@MainActor @preconcurrency public protocol ButtonStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Configuration) -> Body
  typealias Configuration = ButtonStyleConfiguration
}

/// How the built-in styles look.
struct _ApxButtonLook: Equatable {
  var isPlain = false, hasPlate = false, isProminent = false
#if canImport(UIKit)
  var glass: Glass?
#endif
}
/// UNDOCUMENTED: the room around a label and the corners of its plate; they are those of UIButton.Configuration.
struct _ApxButtonMetrics { var x: CGFloat = 12, y: CGFloat = 7, corner = _ApxPlate.Corner.radius(8), font: Font?, fills = false }
struct _ApxLookButton: View {
  let configuration: PrimitiveButtonStyleConfiguration, look: _ApxButtonLook
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.tintStyle) private var tint
#if canImport(UIKit)
  @Environment(\.controlSize) private var size
  @Environment(\._buttonBorderShape) private var shape
  @Environment(\.buttonSizing) private var sizing
  private var metrics: _ApxButtonMetrics {
    var m = _ApxButtonMetrics(fills: sizing == .flexible)
    switch size {
    case .mini, .small: m = _ApxButtonMetrics(x: 10, y: 5, corner: .radius(6), font: .subheadline, fills: m.fills)
    case .large, .extraLarge: m = _ApxButtonMetrics(x: 20, y: 14, corner: .radius(12), font: nil, fills: m.fills)
    default: break
    }
    switch shape.kind {
    case .automatic, .rounded(nil): break
    case .rounded(let r?): m.corner = .radius(r)
    case .capsule: m.corner = .capsule
    case .circle: m.corner = .circle; m.x = m.y
    }
    return m
  }
#else
  private var metrics: _ApxButtonMetrics { _ApxButtonMetrics() }
#endif
  var body: some View {
    let own = configuration.role?.kind == .destructive ? AnyShapeStyle(Color.red) : tint
    let color = isEnabled ? own : AnyShapeStyle(Color.gray.opacity(0.6)), m = metrics
    _ApxPress(action: configuration.action) { _ in
      if look.isPlain { configuration.label }
      else if !look.hasPlate { configuration.label.foregroundStyle(color) }
      else {
        configuration.label.foregroundStyle(look.isProminent ? AnyShapeStyle(Color.white) : color)
          .transformEnvironment(\.font) { if $0 == nil { $0 = m.font } }
          .frame(maxWidth: m.fills ? .infinity : nil)
          .padding(.horizontal, m.x).padding(.vertical, m.y)
          .modifier(plate(color, m))
      }
    }
  }
#if canImport(UIKit)
  private func plate(_ color: AnyShapeStyle, _ m: _ApxButtonMetrics) -> _ApxButtonPlate { _ApxButtonPlate(flat: flat(color, m), glass: look.glass) }
#else
  private func plate(_ color: AnyShapeStyle, _ m: _ApxButtonMetrics) -> _ApxPlate { flat(color, m) }
#endif
  private func flat(_ color: AnyShapeStyle, _ m: _ApxButtonMetrics) -> _ApxPlate {
    _ApxPlate(style: color, opacity: look.isProminent ? 1 : 0.15, corner: m.corner)
  }
}
public struct DefaultButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook()) } }
public struct PlainButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(isPlain: true)) } }
public struct BorderlessButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook()) } }
public struct BorderedButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(hasPlate: true)) } }
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(hasPlate: true, isProminent: true)) } }
extension PrimitiveButtonStyle where Self == DefaultButtonStyle { @inlinable nonisolated public static var automatic: DefaultButtonStyle { DefaultButtonStyle() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { @inlinable nonisolated public static var plain: PlainButtonStyle { PlainButtonStyle() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { @inlinable nonisolated public static var borderless: BorderlessButtonStyle { BorderlessButtonStyle() } }
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { @inlinable nonisolated public static var bordered: BorderedButtonStyle { BorderedButtonStyle() } }
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { @inlinable nonisolated public static var borderedProminent: BorderedProminentButtonStyle { BorderedProminentButtonStyle() } }

/// The style in the environment, without its type. A style is applied to the buttons in its own body with the one around it.
class _ApxButtonStyling {
  func body(_ c: PrimitiveButtonStyleConfiguration, _ n: _ApxNode) -> AnyView { fatalError() }
  func isSame(_ o: _ApxButtonStyling) -> Bool { false }
  var outer: _ApxButtonStyling?
}
final class _ApxPrimitiveStyling<S: PrimitiveButtonStyle>: _ApxButtonStyling {
  let style: S
  init(_ s: S, _ o: _ApxButtonStyling?) { style = s; super.init(); outer = o }
  override func body(_ c: PrimitiveButtonStyleConfiguration, _ n: _ApxNode) -> AnyView { var s = style; _apxAttachProperties(of: &s, n); return AnyView(s.makeBody(configuration: c)) }
  override func isSame(_ o: _ApxButtonStyling) -> Bool { (o as? _ApxPrimitiveStyling<S>).map { _apxSame($0.style, style) } ?? false }
}
final class _ApxAppStyling<S: ButtonStyle>: _ApxButtonStyling {
  let style: S
  init(_ s: S, _ o: _ApxButtonStyling?) { style = s; super.init(); outer = o }
  override func body(_ c: PrimitiveButtonStyleConfiguration, _ n: _ApxNode) -> AnyView {
    var s = style
    _apxAttachProperties(of: &s, n)
    return AnyView(_ApxPress(action: c.action) { [s] in s.makeBody(configuration: ButtonStyleConfiguration(role: c.role, label: .init(c.label.view), isPressed: $0)) })
  }
  override func isSame(_ o: _ApxButtonStyling) -> Bool { (o as? _ApxAppStyling<S>).map { _apxSame($0.style, style) } ?? false }
}
extension EnvironmentValues {
  private enum Style {}
  var buttonStyling: _ApxButtonStyling? {
    get { self[_ApxKey(Style.self, nil)] }
    set { self[_ApxKey(Style.self, nil)] = newValue }
  }
}
struct _ApxButtonStyleModifier<S>: ViewModifier {
  typealias Body = Never
  let style: S, make: (S, _ApxButtonStyling?) -> _ApxButtonStyling
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { $0.buttonStyling = m.make(m.style, $0.buttonStyling) }
  }
}
extension View {
  nonisolated public func buttonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View { modifier(_ApxButtonStyleModifier(style: style, make: { _ApxPrimitiveStyling($0, $1) })) }
  nonisolated public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View { modifier(_ApxButtonStyleModifier(style: style, make: { _ApxAppStyling($0, $1) })) }
}

/// A button is data: its action and label. What it looks like is the style's.
final class _ApxStyledButtonNode: _ApxNode, _ApxActionNode {
  private var configuration: PrimitiveButtonStyleConfiguration?
  func show(_ c: PrimitiveButtonStyleConfiguration) { configuration = c; update() }
  override func update() {
    guard let c = configuration else { return }
    let styling = context.environment.buttonStyling
    var inner = context
    if let styling { inner.environment = styleless(styling) }
    only(_apxTracking(self) { styling?.body(c, self) ?? AnyView(_ApxLookButton(configuration: c, look: _ApxButtonLook())) }, inner)
  }
  // The same object for the same environment, so that an unchanged label is skipped.
  private var from: _ApxEnvironmentEntry?, made: EnvironmentValues?
  private func styleless(_ s: _ApxButtonStyling) -> EnvironmentValues {
    if let made, from === context.environment.head { return made }
    var e = context.environment
    e.buttonStyling = s.outer
    from = context.environment.head; made = e; return e
  }
  var action: _ApxAction {
    let c = configuration!
    return _ApxAction(title: _apxTitle(self), image: _apxPicture(self), isDestructive: c.role?.kind == .destructive, isCancel: c.role?.kind == .cancel, isEnabled: context.environment.isEnabled, run: c.action)
  }
}
/// The texts below a node, as one title.
func _apxTitle(_ n: _ApxNode) -> String {
  if let t = n as? _ApxTextNode { return t.text?.string(t.context.environment) ?? "" }
  if let w = n as? _ApxWrapper { return _apxTitle(w.inside) }
  if n is _ApxLabel, let t = n.parent as? _ApxTextNode { return _apxTitle(t) }        // an element is the text's label
  return n.children.map(_apxTitle).filter { !$0.isEmpty }.joined(separator: " ")
}

/// The first image below a node.
/// With `variant` a symbol in another form of it.
func _apxPicture(_ n: _ApxNode, as variant: SymbolVariants? = nil) -> AnyObject? {
#if canImport(UIKit)
  if let i = n as? _ApxImageNode {
    guard let variant, let image = i.last else { return i.ui.image }
    var e = i.context.environment
    e.symbolVariants = variant
    return image.picture(e)
  }
  if let w = n as? _ApxWrapper { return _apxPicture(w.inside, as: variant) }
  for c in n.children { if let i = _apxPicture(c, as: variant) { return i } }
#endif
  return nil
}

/// The part that takes the touch.
struct _ApxPress<L: View>: View {
  typealias Body = Never
  let action: () -> Void, label: (Bool) -> L
  init(action: @escaping () -> Void, @ViewBuilder label: @escaping (Bool) -> L) { self.action = action; self.label = label }
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxControl ?? _ApxControl(cx)
    n.context = cx; n.press = v.action
    n.enable(cx.environment.isEnabled)
    n.show = { [unowned n] in
      n.label(_apxTracking(n) { v.label(n.isPressed) }, n.context.inside)
#if canImport(UIKit)
      n.repeatPress(n.isPressed && n.context.environment.buttonRepeatBehavior == .enabled)
#endif
    }
    n.show()
#if canImport(UIKit)
    n.takeShortcut(cx.environment)
#endif
    return n
  }
}

/// A plain plate behind a button's label.
struct _ApxPlate: ViewModifier {
  typealias Body = Never
  enum Corner: Equatable { case radius(CGFloat), capsule, circle }
  let style: AnyShapeStyle, opacity: Double, corner: Corner
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxPlateWrapper>.make(m, c, old, cx, new: { _ApxPlateWrapper($0, $1) }, tune: { w, m in w.show(m) })
  }
}
final class _ApxPlateWrapper: _ApxWrapper {
  private let plate = _ApxView()
  private var corner = _ApxPlate.Corner.radius(0)
  override var view: _ApxView? { plate }
  func show(_ m: _ApxPlate) {
#if canImport(UIKit)
    plate.backgroundColor = _ApxFill.opacity(m.opacity, m.style.box.fill(context.environment, 0)).uiColor
#endif
    if corner != m.corner { corner = m.corner; sizeChanged() }
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let s = super.measure(p), d = max(s.width, s.height)
    return corner == .circle ? CGSize(width: d, height: d) : s
  }
  override func arrange(_ r: CGRect) {
#if canImport(UIKit)
    if case .radius(let v) = corner { plate.layer.cornerRadius = min(v, r.height / 2) } else { plate.layer.cornerRadius = min(r.width, r.height) / 2 }
#endif
    if corner != .circle { return super.arrange(r) }
    let s = inside.size(asked)
    setFrame(plate, r)
    inside.place(CGRect(x: (r.width - s.width) / 2, y: (r.height - s.height) / 2, width: s.width, height: s.height), asked)
  }
}

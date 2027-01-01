// Toggle: a switch, or a button that stays down.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct ToggleStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let label: Label
  @Binding public var isOn: Bool
  /// Of several values some are on: a switch then shows off.
  public var isMixed: Bool
}
public protocol ToggleStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = ToggleStyleConfiguration
}
public struct Toggle<Label: View>: View {
  let isOn: Binding<Bool>, isMixed: Bool, label: Label
  nonisolated public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) { self.isOn = isOn; isMixed = false; self.label = label() }
  /// On when all are; to turn it sets all.
  nonisolated public init<C: RandomAccessCollection>(sources: C, isOn: KeyPath<C.Element, Binding<Bool>>, @ViewBuilder label: () -> Label) {
    let all = sources.map { $0[keyPath: isOn] }, on = all.filter(\.wrappedValue).count
    self.isOn = Binding(get: { all.allSatisfy(\.wrappedValue) }, set: { for b in all { b.wrappedValue = $0 } })
    isMixed = on > 0 && on < all.count; self.label = label()
  }
  public var body: some View {
    _ApxStyledControl(ToggleStyleConfiguration(label: .init(_apx: AnyView(label)), isOn: isOn, isMixed: isMixed), action: { [isOn] n in
      _ApxAction(title: _apxTitle(n), image: _apxPicture(n), isOn: isOn.wrappedValue, isEnabled: n.context.environment.isEnabled, run: { isOn.wrappedValue.toggle() })
    }, standard: { AnyView(DefaultToggleStyle().makeBody(configuration: $0)) })
  }
}
extension Toggle where Label == ToggleStyleConfiguration.Label {
  /// In the body of a style: the toggle itself, in the style around it.
  nonisolated public init(_ configuration: ToggleStyleConfiguration) { isOn = configuration.$isOn; isMixed = configuration.isMixed; label = configuration.label }
}
extension Toggle where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
  nonisolated public init<C: RandomAccessCollection>(_ titleKey: LocalizedStringKey, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) { self.init(sources: sources, isOn: isOn) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) { self.init(sources: sources, isOn: isOn) { Text(title) } }
}
extension Toggle where Label == SwiftUI.Label<Text, Image> {
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { SwiftUI.Label(titleKey, systemImage: systemImage) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { SwiftUI.Label(title, systemImage: systemImage) } }
}

public struct DefaultToggleStyle: ToggleStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { SwitchToggleStyle().makeBody(configuration: configuration) } }
public struct SwitchToggleStyle: ToggleStyle {
  let tint: Color?
  nonisolated public init() { tint = nil }
  nonisolated public init(tint: Color) { self.tint = tint }
  public func makeBody(configuration: Configuration) -> some View { _ApxControlRow(configuration.label) { _ApxSwitch(isOn: configuration.$isOn, tint: tint) } }
}
/// UNDOCUMENTED: how strong the plate is that says that it is on.
public struct ButtonToggleStyle: ToggleStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { _ApxToggleButton(configuration: configuration) }
}
struct _ApxToggleButton: View {
  let configuration: ToggleStyleConfiguration
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.tintStyle) private var tint
  var body: some View {
    let isOn = configuration.isOn, color = isEnabled ? tint : AnyShapeStyle(Color.gray.opacity(0.6))
    _ApxPress(action: { configuration.isOn.toggle() }) { _ in
      configuration.label.foregroundStyle(color).padding(.horizontal, 12).padding(.vertical, 7).modifier(_ApxPlate(style: color, opacity: isOn ? 0.18 : 0, corner: .radius(8)))
    }
  }
}
extension ToggleStyle where Self == DefaultToggleStyle { @inlinable nonisolated public static var automatic: DefaultToggleStyle { DefaultToggleStyle() } }
extension ToggleStyle where Self == SwitchToggleStyle { @inlinable nonisolated public static var `switch`: SwitchToggleStyle { SwitchToggleStyle() } }
extension ToggleStyle where Self == ButtonToggleStyle { @inlinable nonisolated public static var button: ButtonToggleStyle { ButtonToggleStyle() } }
extension View {
  nonisolated public func toggleStyle<S: ToggleStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, ToggleStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}

struct _ApxSwitch: View {
  typealias Body = Never
  let isOn: Binding<Bool>, tint: Color?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSwitchNode ?? _ApxSwitchNode(v, cx), e = cx.environment
    n.context = cx; n.value = v
    n.ui.isEnabled = e.isEnabled
    n.ui.onTintColor = v.tint.map { $0.box.kind.fill(e).uiColor } ?? e.tint.map { $0.box.fill(e, 0).uiColor }
    if n === old { n.sync() } else { n.ui.isOn = v.isOn.wrappedValue }
    return n
  }
}
final class _ApxSwitchNode: _ApxValueNode<UISwitch> {
  var value: _ApxSwitch
  init(_ v: _ApxSwitch, _ cx: _ApxContext) {
    value = v; super.init(UISwitch(), cx)
    on(ui, .valueChanged, -10) { [weak self] in guard let self else { return }; self.value.isOn.write(self.ui.isOn); self.syncLater() }
  }
  override func sync() { let v = value.isOn.wrappedValue; if ui.isOn != v { ui.setOn(v, animated: ui.window != nil) } }
  override func measure(_ p: ProposedViewSize) -> CGSize { ui.intrinsicContentSize }
}
#endif

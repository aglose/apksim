// GroupBox and ControlGroup.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: GroupBox

public struct GroupBox<Label: View, Content: View>: View {
  let label: Label, content: Content
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.content = content(); self.label = label() }
  nonisolated public init(label: Label, @ViewBuilder content: () -> Content) { self.content = content(); self.label = label }
  public var body: some View {
    _ApxStyledControl(GroupBoxStyleConfiguration(label: .init(_apx: AnyView(label)), content: .init(_apx: AnyView(content)))) { AnyView(DefaultGroupBoxStyle().makeBody(configuration: $0)) }
  }
}
extension GroupBox where Label == EmptyView { nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content(); label = EmptyView() } }
extension GroupBox where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.content = content(); label = Text(titleKey) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.content = content(); label = Text(title) }
}
extension GroupBox where Label == GroupBoxStyleConfiguration.Label, Content == GroupBoxStyleConfiguration.Content {
  nonisolated public init(_ configuration: GroupBoxStyleConfiguration) { label = configuration.label; content = configuration.content }
}
public struct GroupBoxStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Content: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let label: Label
  public let content: Content
}
public protocol GroupBoxStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = GroupBoxStyleConfiguration
}
/// UNDOCUMENTED: the room and the corners of the plate.
public struct DefaultGroupBoxStyle: GroupBoxStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 8) { c.label.font(.headline); VStack(spacing: 8) { c.content } }
      .padding(16).modifier(_ApxPlate(style: AnyShapeStyle(Color(uiColor: .secondarySystemBackground)), opacity: 1, corner: .radius(10)))
  }
}
extension GroupBoxStyle where Self == DefaultGroupBoxStyle { @inlinable nonisolated public static var automatic: DefaultGroupBoxStyle { DefaultGroupBoxStyle() } }

// MARK: ControlGroup

public struct ControlGroup<Content: View>: View {
  let content: Content
  var label: AnyView?
  nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
  public var body: some View {
    _ApxStyledControl(ControlGroupStyleConfiguration(content: .init(_apx: AnyView(content)), label: .init(_apx: label ?? AnyView(EmptyView())))) { AnyView(AutomaticControlGroupStyle().makeBody(configuration: $0)) }
  }
}
extension ControlGroup {
  nonisolated public init<C: View, L: View>(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) where Content == LabeledControlGroupContent<C, L> { let l = label(); self.content = LabeledControlGroupContent(content: content(), label: l); self.label = AnyView(l) }
  nonisolated public init<C: View>(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> C) where Content == LabeledControlGroupContent<C, Text> { self.init(content: content) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<C: View, S: StringProtocol>(_ title: S, @ViewBuilder content: () -> C) where Content == LabeledControlGroupContent<C, Text> { self.init(content: content) { Text(title) } }
  nonisolated public init<C: View>(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> C) where Content == LabeledControlGroupContent<C, SwiftUI.Label<Text, Image>> { self.init(content: content) { SwiftUI.Label(titleKey, systemImage: systemImage) } }
}
extension ControlGroup where Content == ControlGroupStyleConfiguration.Content { nonisolated public init(_ configuration: ControlGroupStyleConfiguration) { content = configuration.content; label = AnyView(configuration.label) } }
public struct LabeledControlGroupContent<Content: View, Label: View>: View { let content: Content, label: Label; public var body: some View { content } }
public struct ControlGroupStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Content: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let content: Content
  public let label: Label
}
public protocol ControlGroupStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = ControlGroupStyleConfiguration
}
/// UNDOCUMENTED: buttons on plates that nearly touch.
public struct AutomaticControlGroupStyle: ControlGroupStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.content }.buttonStyle(BorderedButtonStyle()) }
}
/// As the buttons of a bar.
public struct NavigationControlGroupStyle: ControlGroupStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { HStack(spacing: 16) { configuration.content } } }
/// Documented: outside of a menu it looks as segments do.
public struct PaletteControlGroupStyle: ControlGroupStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.content }.buttonStyle(BorderlessButtonStyle()).padding(.horizontal, 8).frame(minHeight: 32).background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9)) }
}
public struct MenuControlGroupStyle: ControlGroupStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Menu { configuration.content } label: { configuration.label } } }
public struct CompactMenuControlGroupStyle: ControlGroupStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Menu { configuration.content } label: { configuration.label } } }
extension ControlGroupStyle where Self == AutomaticControlGroupStyle { @inlinable nonisolated public static var automatic: AutomaticControlGroupStyle { AutomaticControlGroupStyle() } }
extension ControlGroupStyle where Self == NavigationControlGroupStyle { @inlinable nonisolated public static var navigation: NavigationControlGroupStyle { NavigationControlGroupStyle() } }
extension ControlGroupStyle where Self == PaletteControlGroupStyle { @inlinable nonisolated public static var palette: PaletteControlGroupStyle { PaletteControlGroupStyle() } }
extension ControlGroupStyle where Self == MenuControlGroupStyle { @inlinable nonisolated public static var menu: MenuControlGroupStyle { MenuControlGroupStyle() } }
extension ControlGroupStyle where Self == CompactMenuControlGroupStyle { @inlinable nonisolated public static var compactMenu: CompactMenuControlGroupStyle { CompactMenuControlGroupStyle() } }

extension View {
  nonisolated public func groupBoxStyle<S: GroupBoxStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, GroupBoxStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
  nonisolated public func controlGroupStyle<S: ControlGroupStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, ControlGroupStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}

#endif

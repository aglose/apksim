// Label: a title and an icon, and the styles that show one of them or both.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct LabelStyleConfiguration {
  public struct Title: View { public typealias Body = Never; let view: AnyView; init(_ v: AnyView) { view = v }
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v.view, old, cx) } }
  public struct Icon: View { public typealias Body = Never; let view: AnyView; init(_ v: AnyView) { view = v }
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v.view, old, cx) } }
  public var title: Title { Title(titleView) }
  public var icon: Icon { Icon(iconView) }
  let titleView: AnyView, iconView: AnyView
}
public protocol LabelStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = LabelStyleConfiguration
}

public struct Label<Title: View, Icon: View>: View {
  let title: Title, icon: Icon
  nonisolated public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) { self.title = title(); self.icon = icon() }
#if canImport(UIKit)
  @Environment(\.labelStyling) private var style
  public var body: some View {
    // Most labels have no style, and then need no node for one.
    if style == nil { _ApxBarLabel(title: title, icon: icon) } else {
      _ApxStyledControl(LabelStyleConfiguration(titleView: AnyView(title), iconView: AnyView(icon))) { AnyView(DefaultLabelStyle().makeBody(configuration: $0)) }
    }
  }
#else
  public var body: some View { _ApxIconAndTitle(icon: icon, title: title) }
#endif
}
extension Label where Title == Text, Icon == Image {
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage name: String) { self.init(title: { Text(titleKey) }, icon: { Image(systemName: name) }) }
  nonisolated public init(_ titleKey: LocalizedStringKey, image name: String) { self.init(title: { Text(titleKey) }, icon: { Image(name) }) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage name: String) { self.init(title: { Text(title) }, icon: { Image(systemName: name) }) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image name: String) { self.init(title: { Text(title) }, icon: { Image(name) }) }
}
extension Label where Title == LabelStyleConfiguration.Title, Icon == LabelStyleConfiguration.Icon {
  /// In the body of a style: the label itself, in the style around it.
  nonisolated public init(_ configuration: LabelStyleConfiguration) { title = configuration.title; icon = configuration.icon }
}

/// Both in a row, with the room that the environment asks for.
struct _ApxIconAndTitle<I: View, T: View>: View {
  let icon: I, title: T
  @Environment(\.labelIconToTitleSpacing) private var spacing
  @Environment(\.labelReservedIconWidth) private var width
  var body: some View { HStack(spacing: spacing ?? 8) { if let width { icon.frame(minWidth: width) } else { icon }; title } }
}
extension EnvironmentValues {
  private enum Spacing {}
  private enum Width {}
  public internal(set) var labelIconToTitleSpacing: CGFloat? { get { self[_ApxKey(Spacing.self, nil)] } set { self[_ApxKey(Spacing.self, nil)] = newValue } }
  public internal(set) var labelReservedIconWidth: CGFloat? { get { self[_ApxKey(Width.self, nil)] } set { self[_ApxKey(Width.self, nil)] = newValue } }
}
extension View {
  nonisolated public func labelIconToTitleSpacing(_ value: CGFloat) -> some View { environment(\.labelIconToTitleSpacing, value) }
  nonisolated public func labelReservedIconWidth(_ value: CGFloat) -> some View { environment(\.labelReservedIconWidth, value) }
}

public struct DefaultLabelStyle: LabelStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxIconAndTitle(icon: configuration.icon, title: configuration.title) } }
public struct TitleAndIconLabelStyle: LabelStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxIconAndTitle(icon: configuration.icon, title: configuration.title) } }
public struct TitleOnlyLabelStyle: LabelStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration.title } }
public struct IconOnlyLabelStyle: LabelStyle {
  nonisolated public init() {}
#if canImport(UIKit)
  /// The title is still what a screen reader and a menu call it.
  public func makeBody(configuration: Configuration) -> some View { HStack(spacing: 0) { configuration.icon; _ApxControlLabel(label: configuration.title, isHidden: true) }.modifier(_ApxNamedControl()) }
#else
  public func makeBody(configuration: Configuration) -> some View { configuration.icon }
#endif
}
extension LabelStyle where Self == DefaultLabelStyle { @inlinable nonisolated public static var automatic: DefaultLabelStyle { DefaultLabelStyle() } }
extension LabelStyle where Self == TitleAndIconLabelStyle { @inlinable nonisolated public static var titleAndIcon: TitleAndIconLabelStyle { TitleAndIconLabelStyle() } }
extension LabelStyle where Self == TitleOnlyLabelStyle { @inlinable nonisolated public static var titleOnly: TitleOnlyLabelStyle { TitleOnlyLabelStyle() } }
extension LabelStyle where Self == IconOnlyLabelStyle { @inlinable nonisolated public static var iconOnly: IconOnlyLabelStyle { IconOnlyLabelStyle() } }
#if canImport(UIKit)
extension EnvironmentValues { var labelStyling: _ApxStyling<LabelStyleConfiguration>? { self[styling: LabelStyleConfiguration.self] } }
extension View {
  nonisolated public func labelStyle<S: LabelStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, LabelStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}
#endif

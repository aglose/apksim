// DisclosureGroup and its styles.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct DisclosureGroup<Label: View, Content: View>: View {
  let isExpanded: Binding<Bool>?, label: Label, content: () -> Content
  @State private var own = false
  nonisolated init(_ e: Binding<Bool>?, _ l: Label, _ c: @escaping () -> Content) { isExpanded = e; label = l; content = c }
  nonisolated public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) { self.init(nil, label(), content) }
  nonisolated public init(isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) { self.init(isExpanded, label(), content) }
  public var body: some View {
    _ApxStyledControl(DisclosureGroupStyleConfiguration(label: .init(_apx: AnyView(label)), content: .init(_apx: AnyView(_ApxOnceShown(content: content))), isExpanded: isExpanded ?? $own)) {
      AnyView(AutomaticDisclosureGroupStyle().makeBody(configuration: $0))
    }
  }
}
/// Content that is made only once it is shown.
struct _ApxOnceShown<C: View>: View { let content: () -> C; var body: some View { content() } }
extension DisclosureGroup where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) { self.init(nil, Text(titleKey), content) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ label: S, @ViewBuilder content: @escaping () -> Content) { self.init(nil, Text(label), content) }
  nonisolated public init(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) { self.init(isExpanded, Text(titleKey), content) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ label: S, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) { self.init(isExpanded, Text(label), content) }
}
public struct DisclosureGroupStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Content: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let label: Label
  public let content: Content
  @Binding public var isExpanded: Bool
}
public protocol DisclosureGroupStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = DisclosureGroupStyleConfiguration
}
public struct AutomaticDisclosureGroupStyle: DisclosureGroupStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { _ApxDisclosure(configuration: configuration) }
}
extension DisclosureGroupStyle where Self == AutomaticDisclosureGroupStyle { @inlinable nonisolated public static var automatic: AutomaticDisclosureGroupStyle { AutomaticDisclosureGroupStyle() } }
/// In a list the label and each view of the content are rows of their own.
struct _ApxDisclosure: View {
  let configuration: DisclosureGroupStyleConfiguration
  @Environment(\.isRow) private var isRow
  @Environment(\.isEnabled) private var isEnabled
  var body: some View {
    let on = configuration.isExpanded
    let head = _ApxPress(action: { withAnimation { configuration.isExpanded.toggle() } }) { _ in
      HStack(spacing: 8) {
        configuration.label
        Spacer(minLength: 0)
        Image(systemName: on ? "chevron.down" : "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(isEnabled ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.gray))
      }
    }.accessibilityValue(on ? "Expanded" : "Collapsed")
    if isRow {
      head
      if on { configuration.content.padding(.leading, 20) }
    } else { VStack(alignment: .leading, spacing: 8) { head; if on { configuration.content } } }
  }
}

extension View {
  nonisolated public func disclosureGroupStyle<S: DisclosureGroupStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, DisclosureGroupStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}
#endif

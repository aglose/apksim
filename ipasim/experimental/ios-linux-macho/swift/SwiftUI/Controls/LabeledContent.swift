// LabeledContent and its styles.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct LabeledContent<Label, Content> { let label: Label, content: Content }
extension LabeledContent: View where Label: View, Content: View {
  public var body: some View {
    _ApxStyledControl(LabeledContentStyleConfiguration(label: .init(_apx: AnyView(label)), content: .init(_apx: AnyView(content)))) { AnyView(AutomaticLabeledContentStyle().makeBody(configuration: $0)) }
  }
}
extension LabeledContent where Label: View, Content: View {
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.content = content(); self.label = label() }
}
extension LabeledContent where Label == Text, Content: View {
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.content = content(); label = Text(titleKey) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.content = content(); label = Text(title) }
}
extension LabeledContent where Label == Text, Content == Text {
  nonisolated public init<S: StringProtocol>(_ titleKey: LocalizedStringKey, value: S) { label = Text(titleKey); content = Text(value) }
  @_disfavoredOverload nonisolated public init<S1: StringProtocol, S2: StringProtocol>(_ title: S1, value: S2) { label = Text(title); content = Text(value) }
  nonisolated public init<F: FormatStyle>(_ titleKey: LocalizedStringKey, value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { label = Text(titleKey); content = Text(value, format: format) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, F: FormatStyle>(_ title: S, value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { label = Text(title); content = Text(value, format: format) }
}
extension LabeledContent where Label == LabeledContentStyleConfiguration.Label, Content == LabeledContentStyleConfiguration.Content {
  /// In the body of a style: the content itself, in the style around it.
  nonisolated public init(_ configuration: LabeledContentStyleConfiguration) { label = configuration.label; content = configuration.content }
}
public struct LabeledContentStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Content: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let label: Label
  public let content: Content
}
public protocol LabeledContentStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = LabeledContentStyleConfiguration
}
public struct AutomaticLabeledContentStyle: LabeledContentStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View { _ApxLabeledLine(configuration: c) }
}
/// Several views of a label stand one below the other, the first one large.
struct _ApxLabeledLine: View {
  let configuration: LabeledContentStyleConfiguration
  @Environment(\.labelsAreHidden) private var isHidden
  var body: some View {
    if isHidden { configuration.content } else {
      HStack(spacing: 8) { VStack(alignment: .leading, spacing: 2) { configuration.label }; Spacer(minLength: 0); configuration.content.foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }
  }
}
extension LabeledContentStyle where Self == AutomaticLabeledContentStyle { @inlinable nonisolated public static var automatic: AutomaticLabeledContentStyle { AutomaticLabeledContentStyle() } }

extension View {
  nonisolated public func labeledContentStyle<S: LabeledContentStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, LabeledContentStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}
#endif

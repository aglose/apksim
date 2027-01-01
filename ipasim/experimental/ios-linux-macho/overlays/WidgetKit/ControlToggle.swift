import AppIntents
import SwiftUI

public protocol ControlValueProvider {
    associatedtype Value
    var previewValue: Value { get }
    func currentValue() async throws -> Value
}
public protocol AppIntentControlValueProvider {
    associatedtype Configuration: ControlConfigurationIntent
    associatedtype Value
    func previewValue(configuration: Configuration) -> Value
    func currentValue(configuration: Configuration) async throws -> Value
}

@MainActor @preconcurrency public struct ControlWidgetToggleDefaultLabel: View {
    public var body: some View { EmptyView() }
}
@MainActor @preconcurrency public struct ControlWidgetToggle<Label: View, ValueLabel: View, Action>: ControlWidgetTemplate {
    let isOn: Bool
    let action: Action
    let label: () -> Label
    let valueLabel: ((Bool) -> ValueLabel)?
    let set: (Bool) async throws -> Void
    private init(_ isOn: Bool, _ action: Action, _ label: @escaping () -> Label, _ valueLabel: ((Bool) -> ValueLabel)?) where Action: SetValueIntent, Action.ValueType == Bool {
        (self.isOn, self.action, self.label, self.valueLabel) = (isOn, action, label, valueLabel)
        set = { _ = try await _ApxIntents.run(_ApxIntents.setting(action, to: $0), speaks: true) }
    }
    public init(isOn: Bool, action: Action, @ViewBuilder label: @escaping () -> Label, @ViewBuilder valueLabel: @escaping (Bool) -> ValueLabel)
        where Action: SetValueIntent, Action.ValueType == Bool { self.init(isOn, action, label, valueLabel) }
    public init(isOn: Bool, action: Action, @ViewBuilder label: @escaping () -> Label)
        where ValueLabel == ControlWidgetToggleDefaultLabel, Action: SetValueIntent, Action.ValueType == Bool { self.init(isOn, action, label, nil) }
    public var body: Never { noWidgetBody() }
}
extension ControlWidgetToggle where Label == Text {
    public init(_ titleKey: LocalizedStringKey, isOn: Bool, action: Action, @ViewBuilder valueLabel: @escaping (Bool) -> ValueLabel)
        where Action: SetValueIntent, Action.ValueType == Bool { self.init(isOn: isOn, action: action, label: { Text(titleKey) }, valueLabel: valueLabel) }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, isOn: Bool, action: Action, @ViewBuilder valueLabel: @escaping (Bool) -> ValueLabel)
        where Action: SetValueIntent, Action.ValueType == Bool { self.init(isOn: isOn, action: action, label: { Text(titleResource) }, valueLabel: valueLabel) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, isOn: Bool, action: Action, @ViewBuilder valueLabel: @escaping (Bool) -> ValueLabel)
        where Action: SetValueIntent, Action.ValueType == Bool { self.init(isOn: isOn, action: action, label: { Text(title) }, valueLabel: valueLabel) }
}

struct ModifiedTemplate<Base: ControlWidgetTemplate>: ControlWidgetTemplate {
    let body: Base
    var tint: Color?, disabled = false
}
extension ControlWidgetTemplate {
    public func tint(_ tint: Color?) -> some ControlWidgetTemplate { ModifiedTemplate(body: self, tint: tint) }
    public func disabled(_ disabled: Bool) -> some ControlWidgetTemplate { ModifiedTemplate(body: self, disabled: disabled) }
}

@available(iOS 18, *)
public struct WidgetAccentedRenderingMode: Hashable, Sendable {
    let name: String
    public static let fullColor = Self(name: "fullColor"), accented = Self(name: "accented"), desaturated = Self(name: "desaturated"), accentedDesaturated = Self(name: "accentedDesaturated")
}
extension Image {
    /// It counts where the user tints the Home Screen; an image that is shown in the app has its own colours.
    @available(iOS 18, *)
    public func widgetAccentedRenderingMode(_ mode: WidgetAccentedRenderingMode?) -> some View { self }
}
extension WidgetConfiguration {
    @_disfavoredOverload public func configurationDisplayName<S: StringProtocol>(_ name: S) -> some WidgetConfiguration { configurationDisplayName(LocalizedStringKey(String(name))) }
    @_disfavoredOverload public func description<S: StringProtocol>(_ description: S) -> some WidgetConfiguration { self.description(LocalizedStringKey(String(description))) }
}
public struct DynamicIslandExpandedRegionVerticalPlacement: Equatable, Sendable {
    let name: String
    public static let belowIfTooWide = Self(name: "belowIfTooWide")
}
extension View {
    public func dynamicIsland(verticalPlacement: DynamicIslandExpandedRegionVerticalPlacement) -> some View {
        gap("WidgetKit: no Dynamic Island")
        return self
    }
}

// Buttons and toggles whose action is an app intent.
@_exported import AppIntents
import DeveloperToolsSupport
import Foundation
import SwiftUI

@_silgen_name("apx_gap") private func apxGap(_ what: UnsafePointer<CChar>)

/// Performs an intent of the app in the app. What it answers shows only from a card (`_ApxIntents.run`), and an error goes to the log.
private func run<I: AppIntent>(_ intent: I) {
    Task { @MainActor in
        do {
            try await _ApxIntents.run(intent, speaks: false, tapped: true)
        } catch { NSLog("the intent %@ failed: %@", String(describing: I.self), String(describing: error)) }
    }
}

extension Button {
    nonisolated public init<I: AppIntent>(intent: I, @ViewBuilder label: () -> Label) { self.init(action: { run(intent) }, label: label) }
    nonisolated public init(role: ButtonRole?, intent: some AppIntent, @ViewBuilder label: () -> Label) { self.init(role: role, action: { run(intent) }, label: label) }
}
extension Button where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, intent: some AppIntent) { self.init(titleKey, action: { run(intent) }) }
    @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, intent: some AppIntent) { self.init(action: { run(intent) }) { Text(titleResource) } }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, intent: some AppIntent) { self.init(title, action: { run(intent) }) }
    nonisolated public init(_ titleKey: LocalizedStringKey, role: ButtonRole?, intent: some AppIntent) { self.init(titleKey, role: role, action: { run(intent) }) }
    @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, role: ButtonRole?, intent: some AppIntent) { self.init(role: role, action: { run(intent) }) { Text(titleResource) } }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, role: ButtonRole?, intent: some AppIntent) { self.init(title, role: role, action: { run(intent) }) }
}
extension Button where Label == SwiftUI.Label<Text, Image> {
    nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label(titleKey, systemImage: systemImage) }
    }
    @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, systemImage: String, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label { Text(titleResource) } icon: { Image(systemName: systemImage) } }
    }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, systemImage: String, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label(title, systemImage: systemImage) }
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, image: ImageResource, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label { Text(titleKey) } icon: { Image(image) } }
    }
    @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, image: ImageResource, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label { Text(titleResource) } icon: { Image(image) } }
    }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, image: ImageResource, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, action: { run(intent) }) { SwiftUI.Label { Text(title) } icon: { Image(image) } }
    }
}

extension Toggle {
    /// The toggle shows `isOn` as given: the intent changes what the app makes it from.
    nonisolated public init<I: AppIntent>(isOn: Bool, intent: I, @ViewBuilder label: () -> Label) { self.init(isOn: Binding(get: { isOn }, set: { run(_ApxIntents.setting(intent, to: $0)) }), label: label) }
}
extension Toggle where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, isOn: Bool, intent: some AppIntent) { self.init(isOn: isOn, intent: intent) { Text(titleKey) } }
    @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, isOn: Bool, intent: some AppIntent) { self.init(isOn: isOn, intent: intent) { Text(titleResource) } }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, isOn: Bool, intent: some AppIntent) { self.init(isOn: isOn, intent: intent) { Text(title) } }
}

extension View {
    nonisolated public func accessibilityAction<I: AppIntent>(_ actionKind: AccessibilityActionKind = .default, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityAddTraits([]).accessibilityAction(actionKind) { run(intent) }
    }
    nonisolated public func accessibilityAction<I: AppIntent, Label: View>(intent: I, @ViewBuilder label: () -> Label) -> some View { apxGap("AppIntents in SwiftUI: accessibilityAction with a label"); return self }
    nonisolated public func accessibilityAction<I: AppIntent>(named name: Text, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityAddTraits([]).accessibilityAction(named: name) { run(intent) } }
    nonisolated public func accessibilityAction<I: AppIntent>(named nameKey: LocalizedStringKey, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityAddTraits([]).accessibilityAction(named: nameKey) { run(intent) } }
    @_disfavoredOverload nonisolated public func accessibilityAction<I: AppIntent>(named name: some StringProtocol, intent: I) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibilityAddTraits([]).accessibilityAction(named: name) { run(intent) } }
}

/// Leads to the app's page in Shortcuts, which is not here.
@MainActor @preconcurrency public struct ShortcutsLink: View {
    private let action: () -> Void
    nonisolated public init(action: @escaping () -> Void = {}) { self.action = action }
    public var body: some View {
        Button {
            apxGap("AppIntents: ShortcutsLink, as there is no Shortcuts app")
            action()
        } label: { Label("Shortcuts", systemImage: "square.2.layers.3d.fill").padding(.horizontal, 6) }.buttonStyle(.borderedProminent).tint(.black)
    }
}

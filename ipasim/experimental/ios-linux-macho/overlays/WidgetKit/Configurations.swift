// Configuration values keep the provider and the app's content builder alive. No extension
// host is available to start them here, so construction never asks for a timeline.
import Foundation
import SwiftUI
import Intents
import AppIntents
import ActivityKit

func noWidgetBody() -> Never {
    gap("WidgetKit: a primitive widget configuration has no body")
    fatalError("WidgetKit cannot evaluate a primitive body")
}

extension Widget {
    @MainActor public static func main() { gap("WidgetKit: no widget extension host") }
}
extension WidgetBundle {
    @MainActor public static func main() { gap("WidgetKit: no widget bundle host") }
}

@MainActor @preconcurrency public struct StaticConfiguration<Content: View>: WidgetConfiguration {
    let kind: String
    let provider: any TimelineProvider
    let content: Any
    public init<P: TimelineProvider>(kind: String, provider: P, @ViewBuilder content: @escaping (P.Entry) -> Content) {
        self.kind = kind
        self.provider = provider
        self.content = content
    }
    public var body: Never { noWidgetBody() }
}

@MainActor @preconcurrency public struct IntentConfiguration<Intent: INIntent, Content: View>: WidgetConfiguration {
    let kind: String
    let provider: any IntentTimelineProvider
    let content: Any
    public init<P: IntentTimelineProvider>(kind: String, intent: Intent.Type, provider: P,
                                          @ViewBuilder content: @escaping (P.Entry) -> Content) where P.Intent == Intent {
        self.kind = kind
        self.provider = provider
        self.content = content
    }
    public var body: Never { noWidgetBody() }
}

@MainActor @preconcurrency public struct AppIntentConfiguration<Intent: WidgetConfigurationIntent, Content: View>: WidgetConfiguration {
    let kind: String
    let provider: any AppIntentTimelineProvider
    let content: Any
    public init<P: AppIntentTimelineProvider>(kind: String, intent: Intent.Type, provider: P,
                                             @ViewBuilder content: @escaping (P.Entry) -> Content) where P.Intent == Intent {
        self.kind = kind
        self.provider = provider
        self.content = content
    }
    public var body: Never { noWidgetBody() }
}

@MainActor @preconcurrency public struct ActivityConfiguration<Attributes: ActivityAttributes>: WidgetConfiguration {
    let content: Any
    let island: (ActivityViewContext<Attributes>) -> DynamicIsland
    public init<Content: View>(for attributes: Attributes.Type,
                               @ViewBuilder content: @escaping (ActivityViewContext<Attributes>) -> Content,
                               dynamicIsland: @escaping (ActivityViewContext<Attributes>) -> DynamicIsland) {
        self.content = content
        island = dynamicIsland
    }
    public var body: Never { noWidgetBody() }
}

private enum WidgetOption {
    case name(LocalizedStringKey), description(LocalizedStringKey), families([WidgetFamily]), noMargins
}
private struct ConfiguredWidget<Base: WidgetConfiguration>: WidgetConfiguration {
    let body: Base
    let option: WidgetOption
}
extension WidgetConfiguration {
    public func configurationDisplayName(_ name: LocalizedStringKey) -> some WidgetConfiguration {
        ConfiguredWidget(body: self, option: .name(name))
    }
    public func description(_ description: LocalizedStringKey) -> some WidgetConfiguration {
        ConfiguredWidget(body: self, option: .description(description))
    }
    public func supportedFamilies(_ families: [WidgetFamily]) -> some WidgetConfiguration {
        ConfiguredWidget(body: self, option: .families(families))
    }
    public func _contentMarginsDisabled() -> some WidgetConfiguration {
        ConfiguredWidget(body: self, option: .noMargins)
    }
    public func contentMarginsDisabled() -> some WidgetConfiguration { _contentMarginsDisabled() }
}

@available(iOS 16, *)
public struct WidgetRenderingMode: Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public static let fullColor = Self(description: "fullColor"), accented = Self(description: "accented"), vibrant = Self(description: "vibrant")
}
private enum ModeKey: EnvironmentKey {
    static let defaultValue: String? = nil
}
@available(iOS 16, *)
extension EnvironmentValues {
    public var widgetRenderingMode: WidgetRenderingMode {
        get { self[ModeKey.self].map(WidgetRenderingMode.init(description:)) ?? .fullColor }
        set { self[ModeKey.self] = newValue.description }
    }
}

private enum FamilyKey: EnvironmentKey {
    static let defaultValue = WidgetFamily.systemMedium
}
extension EnvironmentValues {
    public var widgetFamily: WidgetFamily { self[FamilyKey.self] }
    // What a view sees that no widget holds.
    public var showsWidgetContainerBackground: Bool { true }
    public var showsWidgetLabel: Bool { false }
    public var widgetContentMargins: EdgeInsets { EdgeInsets() }
}
extension ContainerBackgroundPlacement {
    // Some Xcode clients import this getter from WidgetKit, others from SwiftUI.
    @_disfavoredOverload public static var widget: ContainerBackgroundPlacement {
        var placement = Self.navigation
        placement._apx.name = "widget"
        return placement
    }
}

public struct AccessoryWidgetBackground: View {
    public init() {}
    public var body: some View {
        gap("WidgetKit: accessory background without a widget host")
        return EmptyView()
    }
}

private enum WidgetAppearance {
    case label(LocalizedStringKey), url(URL?), accentable(Bool), background(Color?), foreground(Color?)
}
private struct WidgetView<Content: View>: View {
    let content: Content
    let appearance: WidgetAppearance
    var body: Content {
        gap("WidgetKit: widget appearance ignored outside a widget host")
        return content
    }
}
extension View {
    public func widgetLabel(_ label: LocalizedStringKey) -> some View {
        WidgetView(content: self, appearance: .label(label))
    }
    public func widgetAccentable(_ accentable: Bool = true) -> some View {
        WidgetView(content: self, appearance: .accentable(accentable))
    }
    public func widgetURL(_ url: URL?) -> some View {
        WidgetView(content: self, appearance: .url(url))
    }
    public func activityBackgroundTint(_ color: Color?) -> some View {
        WidgetView(content: self, appearance: .background(color))
    }
    public func activitySystemActionForegroundColor(_ color: Color?) -> some View {
        WidgetView(content: self, appearance: .foreground(color))
    }
}

public struct LevelOfDetail: Equatable, Sendable {
    let isSimplified: Bool
    public static let `default` = Self(isSimplified: false), simplified = Self(isSimplified: true)
}
private enum DetailKey: EnvironmentKey { static let defaultValue = LevelOfDetail.default }
extension EnvironmentValues {
    public var levelOfDetail: LevelOfDetail { get { self[DetailKey.self] } set { self[DetailKey.self] = newValue } }
}

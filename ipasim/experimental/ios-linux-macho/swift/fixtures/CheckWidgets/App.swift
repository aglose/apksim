import ActivityKit
import AppIntents
import Foundation
import Intents
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    var date: Date
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .distantPast) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

struct MediaProvider: IntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .distantPast) }
    func getSnapshot(for configuration: INPlayMediaIntent, in context: Context, completion: @escaping (Entry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(for configuration: INPlayMediaIntent, in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

struct Status: ActivityAttributes {
    struct ContentState: Codable, Hashable { var count: Int }
}

struct Version: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Version"
}

struct VersionProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .distantPast) }
    func snapshot(for configuration: Version, in context: Context) async -> Entry { placeholder(in: context) }
    func timeline(for configuration: Version, in context: Context) async -> Timeline<Entry> {
        Timeline(entries: [placeholder(in: context)], policy: .atEnd)
    }
}

@available(iOS 18, *)
struct RefreshConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Refresh configuration"
}

@available(iOS 18, *)
struct Refresh: AppIntent {
    static var title: LocalizedStringResource = "Refresh"
    func perform() async throws -> some IntentResult { .result() }
}

@main struct CheckWidgets {
    @MainActor static func main() {
        let widget = StaticConfiguration(kind: "status", provider: Provider()) { _ in
            Text("Status")
        }.configurationDisplayName("Status").description("Last update")
            .supportedFamilies([.systemSmall, .systemMedium]).contentMarginsDisabled()
        let intent = AppIntentConfiguration(kind: "version", intent: Version.self, provider: VersionProvider()) { _ in
            Text("Version")
        }
        let media = IntentConfiguration(kind: "media", intent: INPlayMediaIntent.self, provider: MediaProvider()) { _ in
            Text("Media")
        }
        let activity = ActivityConfiguration(for: Status.self) { context in
            Text("Status").activityBackgroundTint(.blue).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { _ in island() }
        let view = AccessoryWidgetBackground().widgetAccentable().widgetURL(nil).widgetLabel("Status")
        var count = 0
        func regionLabel() -> Text {
            count += 1
            return Text("Status")
        }
        let region = DynamicIslandExpandedRegion(.bottom) { regionLabel() }
        precondition(count == 1)
        withExtendedLifetime((widget, intent, media, activity, view, region, island(), ContainerBackgroundPlacement.widget)) {}
        let family = EnvironmentValues().widgetFamily
        precondition(family == .systemMedium)
        precondition(WidgetFamily(rawValue: 1) == family)
        if #available(iOS 18, *) {
            let control = StaticControlConfiguration(kind: "refresh") {
                ControlWidgetButton(action: Refresh()) { Text("Refresh") }
            }.displayName("Refresh").description("Refresh status")
            let configurable = AppIntentControlConfiguration(kind: "account", intent: RefreshConfiguration.self) { _ in
                ControlWidgetButton(action: Refresh()) { Text("Refresh") }
            }.promptsForUserConfiguration()
            withExtendedLifetime((control, configurable)) {}
        }
        print("Widget configurations passed")
    }

    @MainActor static func island() -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) { Text("Open") }
            DynamicIslandExpandedRegion(.trailing, priority: 1) { Text("Status") }
        } compactLeading: {
            Text("A")
        } compactTrailing: {
            Text("B")
        } minimal: {
            Text("AB")
        }.keylineTint(.blue)
    }
}

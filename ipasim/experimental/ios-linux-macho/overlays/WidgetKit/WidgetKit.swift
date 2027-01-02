import Foundation
import Intents
import ActivityKit
import AppIntents

@_silgen_name("apx_gap") func gap(_ what: UnsafePointer<CChar>)

public enum WidgetFamily: Int, Hashable {
    case systemSmall, systemMedium, systemLarge, systemExtraLarge, systemExtraLargePortrait
    case accessoryCircular, accessoryCorner, accessoryRectangular, accessoryInline
}
extension WidgetFamily: CustomStringConvertible, CustomDebugStringConvertible, Sendable {
    // The name of the case, which is what `"\(family)"` gives for any enumeration. A name of its own, as `\(self)` would ask this again.
    public var description: String {
        switch self {
        case .systemSmall: return "systemSmall"
        case .systemMedium: return "systemMedium"
        case .systemLarge: return "systemLarge"
        case .systemExtraLarge: return "systemExtraLarge"
        case .systemExtraLargePortrait: return "systemExtraLargePortrait"
        case .accessoryCircular: return "accessoryCircular"
        case .accessoryCorner: return "accessoryCorner"
        case .accessoryRectangular: return "accessoryRectangular"
        case .accessoryInline: return "accessoryInline"
        }
    }
    public var debugDescription: String { description }
}

public struct TimelineEntryRelevance: Hashable, Codable {
    public var score: Float
    public var duration: TimeInterval
    public init(score: Float, duration: TimeInterval = 0) {
        self.score = score
        self.duration = duration
    }
}

public protocol TimelineEntry {
    var date: Date { get }
    var relevance: TimelineEntryRelevance? { get }
}
extension TimelineEntry {
    public var relevance: TimelineEntryRelevance? { nil }
}

public struct TimelineReloadPolicy: Equatable {
    private enum Reload: Equatable { case never, after(Date), atEnd }
    private let reload: Reload
    public static let never = Self(reload: .never)
    public static let atEnd = Self(reload: .atEnd)
    public static func after(_ date: Date) -> Self { Self(reload: .after(date)) }
}

public struct Timeline<EntryType: TimelineEntry> {
    public let entries: [EntryType]
    public let policy: TimelineReloadPolicy
    public init(entries: [EntryType], policy: TimelineReloadPolicy) {
        self.entries = entries
        self.policy = policy
    }
}

public struct TimelineProviderContext {
    public let family: WidgetFamily
    public let isPreview: Bool
    public let displaySize: CGSize
}

public struct WidgetRelevanceAttribute<Configuration> {}
public struct WidgetRelevance<Configuration> {
    private let attributes: [WidgetRelevanceAttribute<Configuration>]
    public init(_ attributes: [WidgetRelevanceAttribute<Configuration>]) { self.attributes = attributes }
}

public protocol TimelineProvider {
    associatedtype Entry: TimelineEntry
    typealias Context = TimelineProviderContext
    func placeholder(in context: Context) -> Entry
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void)
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void)
    func relevance() async -> WidgetRelevance<Void>
}
extension TimelineProvider {
    public func relevance() async -> WidgetRelevance<Void> { WidgetRelevance([]) }
}

public struct AppIntentRecommendation<Intent: WidgetConfigurationIntent> {
    public let intent: Intent
    public let description: String
    public init(intent: Intent, description: String) {
        self.intent = intent
        self.description = description
    }
}

public protocol AppIntentTimelineProvider {
    associatedtype Entry: TimelineEntry
    associatedtype Intent: WidgetConfigurationIntent
    typealias Context = TimelineProviderContext
    func placeholder(in context: Context) -> Entry
    func snapshot(for configuration: Intent, in context: Context) async -> Entry
    func timeline(for configuration: Intent, in context: Context) async -> Timeline<Entry>
    func recommendations() -> [AppIntentRecommendation<Intent>]
    func relevance() async -> WidgetRelevance<Intent>
}
extension AppIntentTimelineProvider {
    public func recommendations() -> [AppIntentRecommendation<Intent>] { [] }
    public func relevance() async -> WidgetRelevance<Intent> { WidgetRelevance([]) }
}

public struct ActivityViewContext<Attributes: ActivityAttributes> {
    public let state: Attributes.ContentState
    public let attributes: Attributes
    public let isStale: Bool
}

public struct DynamicIslandExpandedRegionPosition {
    let index: Int
    public static let leading = Self(index: 0)
    public static let trailing = Self(index: 1)
    public static let center = Self(index: 2)
    public static let bottom = Self(index: 3)
}

public struct WidgetInfo: Hashable, Identifiable, CustomDebugStringConvertible, Sendable {
    public var id: WidgetInfo { self }
    public var debugDescription: String { "WidgetInfo(kind: \(kind), family: \(family))" }
    public let kind: String
    public let family: WidgetFamily
    public func widgetConfigurationIntent<Intent: WidgetConfigurationIntent>(of type: Intent.Type = Intent.self) -> Intent? { nil }
}
public struct ControlInfo: Hashable, Identifiable, Sendable {
    public var id: String { kind }
    public let kind: String }
/// Never made: there are no pushes for widgets.
public struct WidgetPushInfo: Sendable { public let token: Data }
extension WidgetCenter { public var currentPushInfo: WidgetPushInfo? { get async { nil } } }

public class WidgetCenter {
    public static let shared = WidgetCenter()
    private init() {}
    public func getCurrentConfigurations(_ completion: @escaping @Sendable (Result<[WidgetInfo], Error>) -> Void) {
        completion(.success([]))
    }
    public func currentConfigurations() async throws -> [WidgetInfo] { [] }
    public func reloadAllTimelines() { gap("WidgetKit: reloadAllTimelines without a widget host") }
    public func reloadTimelines(ofKind kind: String) { gap("WidgetKit: reloadTimelines without a widget host") }
    public func invalidateConfigurationRecommendations() { gap("WidgetKit: no widget host") }
}

public class ControlCenter {
    public static let shared = ControlCenter()
    private init() {}
    // Those of the runner's own page (ControlHost.swift). Controls of an extension are nowhere.
    public func reloadAllControls() { DispatchQueue.main.async { ControlHost.shared.reload(nil) } }
    public func reloadControls(ofKind kind: String) { DispatchQueue.main.async { ControlHost.shared.reload(kind) } }
    public func currentControls() async throws -> [ControlInfo] { [] }  // the user has put none anywhere
}

public struct IntentRecommendation<Intent: INIntent> {
    public let intent: Intent
    public let description: String
    public init(intent: Intent, description: String) {
        self.intent = intent
        self.description = description
    }
}
public protocol IntentTimelineProvider {
    associatedtype Entry: TimelineEntry
    associatedtype Intent: INIntent
    typealias Context = TimelineProviderContext
    func placeholder(in context: Context) -> Entry
    func getSnapshot(for configuration: Intent, in context: Context, completion: @escaping (Entry) -> Void)
    func getTimeline(for configuration: Intent, in context: Context, completion: @escaping (Timeline<Entry>) -> Void)
    func recommendations() -> [IntentRecommendation<Intent>]
    func relevance() async -> WidgetRelevance<Intent>
}
extension IntentTimelineProvider {
    public func recommendations() -> [IntentRecommendation<Intent>] { [] }
    public func relevance() async -> WidgetRelevance<Intent> { WidgetRelevance([]) }
}

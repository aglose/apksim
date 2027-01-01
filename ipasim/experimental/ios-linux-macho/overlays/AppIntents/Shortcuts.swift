import Foundation

public enum ShortcutTileColor: Sendable { case blue, grape, grayBlue, grayBrown, grayGreen, lightBlue, lime, navy, orange, pink, purple, red, tangerine, teal, yellow }
public enum AppShortcutPhraseToken { case applicationName }
private enum Part { case literal(String), token(AppShortcutPhraseToken), parameter(AnyKeyPath) }

public struct AppShortcutPhrase<Intent: AppIntent>: ExpressibleByStringInterpolation {
    public struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var parts: [Part] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { parts.append(.literal(literal)) }
        public mutating func appendInterpolation(_ token: AppShortcutPhraseToken) { parts.append(.token(token)) }
        public mutating func appendInterpolation<Value, Path: KeyPath<Intent, IntentParameter<Value>>>(_ key: Path) {
            parts.append(.parameter(key))
        }
    }
    private let parts: [Part]
    public init(stringInterpolation: StringInterpolation) { parts = stringInterpolation.parts }
    public init(stringLiteral value: String) { parts = [.literal(value)] }
}

public struct AppShortcut {
    private let intent: any AppIntent
    private let phrases: [Any]
    private let title: LocalizedStringResource?
    private let image: String?
    public init<Intent: AppIntent>(intent: Intent, phrases: [AppShortcutPhrase<Intent>],
                                  shortTitle: LocalizedStringResource, systemImageName: _const String) {
        self.intent = intent
        self.phrases = phrases
        title = shortTitle
        image = systemImageName
    }
    public init<Intent: AppIntent>(intent: Intent, phrases: [AppShortcutPhrase<Intent>],
                                  shortTitle: LocalizedStringResource? = nil, systemImageName: _const String? = nil) {
        self.intent = intent
        self.phrases = phrases
        title = shortTitle
        image = systemImageName
    }
}

@resultBuilder public enum AppShortcutsBuilder {
    public static func buildBlock() -> [AppShortcut] { [] }
    public static func buildExpression(_ expression: AppShortcut) -> AppShortcut { expression }
    public static func buildBlock(_ shortcuts: AppShortcut...) -> [AppShortcut] { shortcuts }
    @_disfavoredOverload public static func buildExpression(_ expression: AppShortcut) -> [AppShortcut] { [expression] }
    public static func buildBlock(_ shortcuts: [AppShortcut]...) -> [AppShortcut] { shortcuts.flatMap { $0 } }
}

public protocol AppShortcutsProvider: Sendable {
    @AppShortcutsBuilder static var appShortcuts: [AppShortcut] { get }
    static var shortcutTileColor: ShortcutTileColor { get }
}
extension AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor { .blue }
    public static func updateAppShortcutParameters() { _ = unsupported("updating shortcuts") }
}

public struct ParameterSummaryString<Intent: AppIntent>: ExpressibleByStringInterpolation {
    public struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var parts: [Part] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { parts.append(.literal(literal)) }
        public mutating func appendInterpolation<Value, Path: KeyPath<Intent, IntentParameter<Value>>>(_ key: Path) {
            parts.append(.parameter(key))
        }
    }
    private let parts: [Part]
    public init(stringInterpolation: StringInterpolation) { parts = stringInterpolation.parts }
    public init(stringLiteral value: String) { parts = [.literal(value)] }
}

public struct IntentParameterSummary<Intent: AppIntent>: ParameterSummary {
    @resultBuilder public enum ParameterKeyPathsBuilder {
        public static func buildBlock(_ keys: PartialKeyPath<Intent>...) -> [PartialKeyPath<Intent>] { keys }
        public static func buildExpression<Value>(_ key: KeyPath<Intent, IntentParameter<Value>>) -> PartialKeyPath<Intent> { key }
    }
    private let string: ParameterSummaryString<Intent>
    private let table: String?
    private let keys: [PartialKeyPath<Intent>]
    public init() {
        string = ""
        table = nil
        keys = []
    }
    public init(_ string: ParameterSummaryString<Intent>, table: String? = nil) {
        self.string = string
        self.table = table
        keys = []
    }
    public init(_ string: ParameterSummaryString<Intent>, table: String? = nil,
                @ParameterKeyPathsBuilder _ content: () -> [PartialKeyPath<Intent>]) {
        self.string = string
        self.table = table
        keys = content()
    }
}
extension AppIntent {
    public typealias Summary = IntentParameterSummary<Self>
}

public protocol IntentPredictionConfiguration { associatedtype Intent: AppIntent }
public struct IntentPrediction<Intent: AppIntent, T>: IntentPredictionConfiguration {
    private let display: () -> DisplayRepresentation
    public init(displayRepresentation: @escaping () -> DisplayRepresentation) where T == Void { display = displayRepresentation }
}
@resultBuilder public enum IntentPredictionsBuilder<Intent: AppIntent> {
    public static func buildBlock<P: IntentPredictionConfiguration>(_ p: P) -> P where Intent == P.Intent { p }
    public static func buildExpression<P: IntentPredictionConfiguration>(_ p: P) -> P where Intent == P.Intent { p }
}
public protocol PredictableIntent: AppIntent {
    associatedtype Prediction: IntentPredictionConfiguration
    @IntentPredictionsBuilder<Self> static var predictionConfiguration: Prediction { get }
}

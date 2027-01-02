import Foundation

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

private enum Unavailable: Error { case noIntentService }
func unsupported(_ operation: String) -> Error {
    gap("AppIntents: " + operation + " without a system intent service")
    return Unavailable.noIntentService
}
public protocol PersistentlyIdentifiable {
    static var persistentIdentifier: String { get }
}
extension PersistentlyIdentifiable {
    // UNDOCUMENTED: the default identifier uses the module-qualified Swift name here.
    public static var persistentIdentifier: String { String(reflecting: Self.self) }
}

public protocol _SupportsAppDependencies {}
public protocol ParameterSummary { associatedtype Intent: AppIntent }
private struct EmptySummary<Intent: AppIntent>: ParameterSummary {}

public struct IntentDescription: ExpressibleByStringLiteral, Sendable {
    public var descriptionText: LocalizedStringResource
    public var categoryName: LocalizedStringResource?
    public var searchKeywords: [LocalizedStringResource]
    public init(_ descriptionText: LocalizedStringResource, categoryName: LocalizedStringResource? = nil,
                searchKeywords: [LocalizedStringResource] = []) {
        self.descriptionText = descriptionText
        self.categoryName = categoryName
        self.searchKeywords = searchKeywords
    }
    public init(stringLiteral value: String) { self.init(LocalizedStringResource(stringLiteral: value)) }
}

public enum IntentAuthenticationPolicy: Sendable { case alwaysAllowed, requiresAuthentication, requiresLocalDeviceAuthentication }
public struct IntentModes: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let background = Self(rawValue: 1)
    public static let foreground = Self(rawValue: 2)
}
public struct IntentExecutionTargets: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let main = Self(rawValue: 1)
    public static let appIntentsExtension = Self(rawValue: 2)
    public static let widgetKitExtension = Self(rawValue: 4)
    public static let `default`: Self = [.main, .appIntentsExtension, .widgetKitExtension]
}

// Kept in an app that names them nowhere: the system finds them, and so does the `intent` command.
@_alwaysEmitConformanceMetadata
public protocol AppIntent: PersistentlyIdentifiable, _SupportsAppDependencies, Sendable {
    associatedtype PerformResult: IntentResult
    associatedtype SummaryContent: ParameterSummary
    static var title: LocalizedStringResource { get }
    static var description: IntentDescription? { get }
    static var openAppWhenRun: Bool { get }
    static var isDiscoverable: Bool { get }
    static var parameterSummary: SummaryContent { get }
    static var authenticationPolicy: IntentAuthenticationPolicy { get }
    static var supportedModes: IntentModes { get }
    static var allowedExecutionTargets: IntentExecutionTargets { get }
    init()
    func perform() async throws -> PerformResult
}
extension AppIntent {
    public static var persistentIdentifier: String { String(reflecting: Self.self) }
    public static var description: IntentDescription? { nil }
    public static var isDiscoverable: Bool { true }
    public static var openAppWhenRun: Bool { false }
    public static var parameterSummary: some ParameterSummary { EmptySummary<Self>() }
    public static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    public static var supportedModes: IntentModes { openAppWhenRun ? .foreground : .background }
    public static var allowedExecutionTargets: IntentExecutionTargets { .default }
}

public protocol WidgetConfigurationIntent: AppIntent {
    associatedtype NeverResult where NeverResult == Never
}
extension WidgetConfigurationIntent {
    public func perform() async throws -> Never { throw unsupported("widget configuration") }
}
public protocol ControlConfigurationIntent: AppIntent {
    associatedtype NeverResult where NeverResult == Never
}
extension ControlConfigurationIntent {
    public func perform() async throws -> Never { throw unsupported("control configuration") }
}
public protocol CustomIntentMigratedAppIntent: AppIntent {
    static var intentClassName: String { get }
}
extension CustomIntentMigratedAppIntent {
    public static var persistentIdentifier: String { intentClassName }
}
public protocol SystemIntent: AppIntent {}
public protocol LiveActivityIntent: SystemIntent {}
public protocol AudioPlaybackIntent: SystemIntent {}
public protocol ForegroundContinuableIntent: AppIntent {}
/// An intent that sets something, as a toggle does: its value is put in before it is performed.
public protocol SetValueIntent: AppIntent {
    associatedtype ValueType: _IntentValue
    var value: ValueType { get set }
}

public struct IntentDialog: ExpressibleByStringInterpolation, Sendable {
    let text: LocalizedStringResource
    var supporting: LocalizedStringResource?
    public init(_ text: LocalizedStringResource) { self.text = text }
    /// What is said where nothing can be shown, and what goes with a view.
    public init(full: LocalizedStringResource, supporting: LocalizedStringResource) { text = full; self.supporting = supporting }
    public init(full: LocalizedStringResource, systemImageName: String) { text = full }
    public init(stringLiteral value: String) { self.init(LocalizedStringResource(stringLiteral: value)) }
    public init(stringInterpolation: String.LocalizationValue.StringInterpolation) {
        self.init(LocalizedStringResource(String.LocalizationValue(stringInterpolation: stringInterpolation)))
    }
    var spoken: String { String(localized: text) }
    /// Beside a view.
    var beside: String { String(localized: supporting ?? text) }
}

/// Makes a parameter's value from one of another type.
public protocol Resolver<Input, Output>: Hashable, Sendable {
    associatedtype Input: _IntentValue
    associatedtype Output: _IntentValue, Sendable
    func resolve(from input: Input, context: IntentParameterContext<Output>) async throws -> Output?
}
/// The parameter whose value is being made. Nothing here runs resolvers yet: a value of another type is not taken.
public struct IntentParameterContext<Value: _IntentValue & Sendable>: AnyIntentValue, Sendable {
    let parameter: IntentParameter<Value>
    private let optionalOverride: Bool?
    init(parameter: IntentParameter<Value>, isOptional: Bool? = nil) {
        self.parameter = parameter
        self.optionalOverride = isOptional
    }
    public var title: LocalizedStringResource { parameter.title }
    public var isOptional: Bool { optionalOverride ?? parameter.isOptional }
    public func requestValue(_ dialog: IntentDialog? = nil) async throws -> Value.ValueType { try await parameter.requestValue(dialog) }
    public func requestDisambiguation(among values: [Value.ValueType], dialog: IntentDialog? = nil) async throws -> Value.ValueType {
        try await parameter.requestDisambiguation(among: values, dialog: dialog)
    }
    public func requestConfirmation(for value: Value.ValueType, dialog: IntentDialog? = nil) async throws -> Bool {
        try await parameter.requestConfirmation(for: value, dialog: dialog)
    }
    public func needsValueError(_ dialog: IntentDialog? = nil) -> AppIntentError { parameter.needsValueError(dialog) }
    public func needsDisambiguationError(among values: [Value.ValueType], dialog: IntentDialog? = nil) -> AppIntentError {
        parameter.needsDisambiguationError(among: values, dialog: dialog)
    }
}
public protocol ResolverSpecification: Hashable, Sendable, Sequence where Element == any Resolver {}
public struct EmptyResolverSpecification<T>: ResolverSpecification {
    public func makeIterator() -> EmptyCollection<any Resolver>.Iterator { .init() }
}
public protocol _IntentValue {
    associatedtype ValueType: _IntentValue = Self
    associatedtype UnwrappedType: _IntentValue = Self
    associatedtype Specification: ResolverSpecification
    static var defaultResolverSpecification: Specification { get }
}
extension _IntentValue {
    public static var defaultResolverSpecification: EmptyResolverSpecification<Self> { .init() }
}
extension String: _IntentValue {}
extension Bool: _IntentValue {}
extension Int: _IntentValue {}
extension Double: _IntentValue {}
extension Date: _IntentValue {}
extension URL: _IntentValue {}
extension Array: _IntentValue where Element: _IntentValue {}
extension Optional: _IntentValue where Wrapped: _IntentValue {
    public typealias ValueType = Wrapped.ValueType
    public typealias UnwrappedType = Wrapped
}

public protocol ProgressReportingIntent: AppIntent {}
extension ProgressReportingIntent {
    public var progress: Progress {
        if let current = Progress.current() { return current }
        _ = unsupported("progress outside an intent invocation")
        return Progress(totalUnitCount: -1)
    }
}

extension Never: AppIntent, IntentResult, _IntentValue {
    public static var title: LocalizedStringResource { fatalError("Never has no intent title") }
    public init() { fatalError("Never is not a runnable intent") }
    public func perform() async throws -> Never { switch self {} }
    public var value: Never? { switch self {} }
}

public struct IntentDonationIdentifier: Hashable, Codable, Sendable {
    private let identifier: UUID
}
public struct IntentDonationManager {
    public static let shared = Self()
    public func donate<Intent: AppIntent>(intent: Intent) async throws -> IntentDonationIdentifier {
        throw unsupported("donation")
    }
}

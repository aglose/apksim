import Foundation

public struct TypeDisplayRepresentation: ExpressibleByStringLiteral, Sendable {
    public let name: LocalizedStringResource
    public let numericFormat: LocalizedStringResource?
    public init(name: LocalizedStringResource, numericFormat: LocalizedStringResource? = nil) {
        self.name = name
        self.numericFormat = numericFormat
    }
    public init(stringLiteral value: String) { self.init(name: LocalizedStringResource(stringLiteral: value)) }
}

public struct DisplayRepresentation: ExpressibleByStringLiteral, Equatable, Sendable {
    public struct Image: Equatable, Codable, Sendable {
        public let systemName: String
        public init(systemName: String) { self.systemName = systemName }
        public init(systemName: String, isTemplate: Bool? = nil) { self.systemName = systemName }
    }
    public let title: LocalizedStringResource
    public let subtitle: LocalizedStringResource?
    public let image: Image?
    public let synonyms: [LocalizedStringResource]
    public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, image: Image? = nil) {
        self.init(title: title, subtitle: subtitle, image: image, synonyms: [])
    }
    public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil,
                image: Image? = nil, synonyms: [LocalizedStringResource]) {
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.synonyms = synonyms
    }
    public init(stringLiteral value: String) { self.init(title: LocalizedStringResource(stringLiteral: value)) }
}

public protocol TypeDisplayRepresentable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { get }
}
public protocol InstanceDisplayRepresentable: CustomLocalizedStringResourceConvertible {
    var displayRepresentation: DisplayRepresentation { get }
}
extension InstanceDisplayRepresentable {
    public var localizedStringResource: LocalizedStringResource { displayRepresentation.title }
}
public protocol CaseDisplayRepresentable: CustomLocalizedStringResourceConvertible, Hashable, CaseIterable {
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { get }
}
extension CaseDisplayRepresentable {
    public var localizedStringResource: LocalizedStringResource {
        guard let representation = Self.caseDisplayRepresentations[self] else {
            fatalError("AppIntents: missing display representation for \(self)")
        }
        return representation.title
    }
}
public protocol DisplayRepresentable: TypeDisplayRepresentable, InstanceDisplayRepresentable {}
public protocol StaticDisplayRepresentable: TypeDisplayRepresentable, CaseDisplayRepresentable {}
public protocol AppValue: _IntentValue, PersistentlyIdentifiable, TypeDisplayRepresentable, Sendable {}
public protocol AppEnum: AppValue, StaticDisplayRepresentable, RawRepresentable where RawValue: LosslessStringConvertible {}
extension AppEnum {
    public static var defaultResolverSpecification: some ResolverSpecification { EmptyResolverSpecification<Self>() }
}

public protocol EntityIdentifierConvertible {
    var entityIdentifierString: String { get }
    static func entityIdentifier(for entityIdentifierString: String) -> Self?
}
extension String: EntityIdentifierConvertible {
    public var entityIdentifierString: String { self }
    public static func entityIdentifier(for string: String) -> String? { string }
}
extension UUID: EntityIdentifierConvertible {
    public var entityIdentifierString: String { uuidString }
    public static func entityIdentifier(for string: String) -> UUID? { UUID(uuidString: string) }
}
extension Int: EntityIdentifierConvertible {
    public var entityIdentifierString: String { String(self) }
    public static func entityIdentifier(for string: String) -> Int? { Int(string) }
}
public protocol AppEntity: AppValue, DisplayRepresentable, Identifiable
    where Self == ValueType, ID: EntityIdentifierConvertible & Sendable {
    associatedtype DefaultQuery: EntityQuery where DefaultQuery.Entity == Self
    static var defaultQuery: DefaultQuery { get }
}
extension AppEntity {
    public static var defaultResolverSpecification: EmptyResolverSpecification<Self> { .init() }
}
public protocol ResultsCollection {
    associatedtype Result: _IntentValue
}
extension Array: ResultsCollection where Element: _IntentValue {
    public typealias Result = Element
}
public protocol DynamicOptionsProvider: _SupportsAppDependencies {
    associatedtype Result: ResultsCollection
    associatedtype DefaultValue: _IntentValue = Result.Result where DefaultValue.ValueType == Result.Result.ValueType
    func results() async throws -> Result
    func defaultResult() async -> DefaultValue?
}
extension DynamicOptionsProvider {
    public func defaultResult() async -> DefaultValue? { nil }
}
public protocol EntityQuery: DynamicOptionsProvider, PersistentlyIdentifiable, Sendable {
    associatedtype Entity: AppEntity where Entity == Result.Result
    associatedtype Result = [Entity]
    init()
    func entities(for identifiers: [Entity.ID]) async throws -> [Entity]
    func suggestedEntities() async throws -> Result
    func displayRepresentations(for identifiers: [Entity.ID]) async throws -> [Entity.ID: DisplayRepresentation]
    static var allowedExecutionTargets: IntentExecutionTargets { get }
}
extension EntityQuery {
    public func results() async throws -> Result { try await suggestedEntities() }
    public func displayRepresentations(for identifiers: [Entity.ID]) async throws -> [Entity.ID: DisplayRepresentation] {
        var representations: [Entity.ID: DisplayRepresentation] = [:]
        for entity in try await entities(for: identifiers) { representations[entity.id] = entity.displayRepresentation }
        return representations
    }
    public static var allowedExecutionTargets: IntentExecutionTargets { .default }
}
public protocol EntityStringQuery: EntityQuery {
    func entities(matching string: String) async throws -> Result
}
/// A query that knows all its entities, and needs to say no more.
public protocol EnumerableEntityQuery: EntityQuery {
    func allEntities() async throws -> Result
}
extension EnumerableEntityQuery {
    public func suggestedEntities() async throws -> Result { try await allEntities() }
    public func entities(for identifiers: [Entity.ID]) async throws -> [Entity] {
        Array(_apx: try await allEntities()).filter { (e: Entity) in identifiers.contains(e.id) }
    }
}

/// How a value is written into the URL of an intent or an entity. nil: it has none now.
@available(iOS 18, *) public protocol CustomURLRepresentationParameterConvertible {
    var urlRepresentationParameter: String? { get }
}
@available(iOS 18, *) extension URL: CustomURLRepresentationParameterConvertible {
    public var urlRepresentationParameter: String? { absoluteString }
}
// UNDOCUMENTED: the name of the type. Of a person's name the locale's usual form is shown.
extension PersonNameComponents: DisplayRepresentable {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation { "Person Name" }
    public var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(formatted())") }
}

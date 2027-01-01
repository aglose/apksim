import Foundation

public enum InputConnectionBehavior { case `default`, connectToPreviousIntentResult, never }
extension String {
    public struct IntentInputOptions {
        public enum KeyboardType { case `default`, asciiCapable, numbersAndPunctuation, URL, numberPad, phonePad, namePhonePad, emailAddress, decimalPad, twitter, webSearch, asciiCapableNumberPad }
        public enum CapitalizationType { case none, words, sentences, allCharacters }
        let keyboard: KeyboardType
        public init(keyboardType: _const KeyboardType = .default, capitalizationType: _const CapitalizationType = .sentences, multiline: _const Bool = false,
                    autocorrect: _const Bool = true, smartQuotes: _const Bool = true, smartDashes: _const Bool = true) { keyboard = keyboardType }
        // UIKeyboardType's number
        var number: Int {
            switch keyboard {
            case .default: return 0
            case .asciiCapable: return 1
            case .numbersAndPunctuation: return 2
            case .URL: return 3
            case .numberPad: return 4
            case .phonePad: return 5
            case .namePhonePad: return 6
            case .emailAddress: return 7
            case .decimalPad: return 8
            case .twitter: return 9
            case .webSearch: return 10
            case .asciiCapableNumberPad: return 11
            }
        }
    }
}
extension Bool {
    public struct IntentDisplayName {
        let yes: LocalizedStringResource, no: LocalizedStringResource
        public init(true yes: LocalizedStringResource, false no: LocalizedStringResource) { (self.yes, self.no) = (yes, no) }
    }
}

/// How the user is asked for a value of the type, and how one is read from the text of a control command.
struct Asking<T> {
    let ask: (_ title: String, _ message: String?) async throws -> T
    let read: (String) async throws -> T?
}

/// A parameter of an intent, or a property of an entity, of whatever type.
public protocol AnyIntentValue: Sendable {
    associatedtype Value: _IntentValue, Sendable
    var title: LocalizedStringResource { get }
    var isOptional: Bool { get }
}

@propertyWrapper
public final class IntentParameter<Value: _IntentValue & Sendable>: AnyIntentValue, @unchecked Sendable {
    public enum IntControlStyle { case stepper, field, slider }
    public enum DoubleControlStyle { case stepper, field, slider }
    public let title: LocalizedStringResource
    public let description: LocalizedStringResource?
    public let defaultValue: Value.UnwrappedType?
    private var supplied: Value?
    private let dialog: IntentDialog?
    private let asking: Asking<Value.ValueType>?
    private let resolvers: [any Resolver]
    private let rangeCheck: ((Value) -> Bool)?

    required init(_ title: LocalizedStringResource, _ description: LocalizedStringResource?, _ value: Value.UnwrappedType?, _ dialog: IntentDialog?,
                  _ asking: Asking<Value.ValueType>?, _ resolvers: [any Resolver] = [], _ rangeCheck: ((Value) -> Bool)? = nil) {
        self.title = title
        self.description = description
        self.dialog = dialog
        self.asking = asking
        self.resolvers = resolvers
        self.rangeCheck = rangeCheck
        defaultValue = value
        supplied = value as? Value
    }
    func containsInRange(_ value: Value) -> Bool { rangeCheck?(value) ?? true }
    /// One of its own with the same value, for a run of the intent.
    func copy() -> Self {
        let p = Self(title, description, defaultValue, dialog, asking, resolvers, rangeCheck)
        p.supplied = supplied
        return p
    }
    public var projectedValue: IntentParameter<Value> { self }
    public var wrappedValue: Value {
        get {
            if let value = supplied { return value }
            if let none = Self.nothing { return none }
            _ = unsupported("resolving a required parameter")
            fatalError("AppIntents: the app must supply the parameter value")
        }
        set { supplied = newValue }
    }
    private static var nothing: Value? { (Value.self as? any ExpressibleByNilLiteral.Type)?.init(nilLiteral: ()) as? Value }

    /// Asks the user. What comes back is the parameter's value from then on.  UNDOCUMENTED: the latter.
    public func requestValue(_ dialog: IntentDialog? = nil) async throws -> Value.ValueType {
        guard let asking else { throw unsupported("asking for a \(Value.ValueType.self)") }
        let value = try await asking.ask(String(localized: title), (dialog ?? self.dialog)?.spoken)
        supplied = value as? Value
        return value
    }
    public func requestDisambiguation(among values: [Value.ValueType], dialog: IntentDialog? = nil) async throws -> Value.ValueType {
        let value = values[try await choose(String(localized: title), dialog?.spoken, values.map(shown))]
        supplied = value as? Value
        return value
    }
    public func requestConfirmation(for value: Value.ValueType, dialog: IntentDialog? = nil) async throws -> Bool {
        try await prompt(String(localized: title), dialog?.spoken ?? "“\(shown(value))”?", ["No", "Yes"]) == 1
    }
    /// To throw from `perform`: the user is asked, and `perform` runs again.
    public func needsValueError(_ dialog: IntentDialog? = nil) -> AppIntentError { AppIntentError(.needsValue(self, dialog)) }
    public func needsDisambiguationError(among values: [Value.ValueType], dialog: IntentDialog? = nil) -> AppIntentError {
        AppIntentError(.needsChoice(dialog) { self.supplied = values[try await choose(String(localized: self.title), dialog?.spoken, values.map(shown))] as? Value })
    }
}
public typealias Parameter<Value: _IntentValue & Sendable> = IntentParameter<Value>

/// What the runner does with parameters of whatever type.
protocol AnyParameter: AnyObject {
    func copy() -> Self
    var isMissing: Bool { get }
    var isOptional: Bool { get }
    func askForValue(_ dialog: IntentDialog?) async throws
    func read(_ text: String) async throws -> Bool
}
extension IntentParameter: AnyParameter {
    var isMissing: Bool { supplied == nil && !isOptional }
    public var isOptional: Bool { Self.nothing != nil }
    func askForValue(_ dialog: IntentDialog?) async throws { _ = try await requestValue(dialog) }
    func resolve(from input: Any) async throws -> Bool {
        let chain: [any Resolver] = resolvers.isEmpty ? Array(Value.defaultResolverSpecification) : resolvers
        for r in chain {
            if let value = try await runResolver(r, input: input, parameter: self) {
                supplied = value
                return true
            }
        }
        return false
    }
    func read(_ text: String) async throws -> Bool {
        if try await resolve(from: text) { return true }
        guard let value = try await asking?.read(text) as? Value else { return false }
        supplied = value
        return true
    }
}

func shown(_ value: Any) -> String {
    if let v = value as? any CustomLocalizedStringResourceConvertible { return String(localized: v.localizedStringResource) }
    return "\(value)"
}
private func number<T: LosslessStringConvertible & Comparable>(_ keyboard: Int, _ range: ClosedRange<T>?) -> Asking<T> {
    let read: (String) -> T? = { text in T(text.trimmingCharacters(in: .whitespaces)).flatMap { range?.contains($0) ?? true ? $0 : nil } }
    return Asking(ask: { title, message in
        var again = message
        while true {
            if let n = read(try await answer(title, again, keyboard)) { return n }
            again = range.map { "A number from \($0.lowerBound) to \($0.upperBound)" } ?? "A number"
        }
    }, read: read)
}
private func text(_ options: String.IntentInputOptions?) -> Asking<String> {
    Asking(ask: { try await answer($0, $1, options?.number ?? 0) }, read: { $0 })
}
private func options<P: DynamicOptionsProvider, T>(_ provider: P) -> Asking<T> {
    func all() async throws -> [T] { (try await provider.results() as? [T]) ?? [] }
    return Asking(ask: { title, message in
        let values = try await all()
        guard !values.isEmpty else { throw AppIntentError(.message("There is nothing to choose from.")) }
        return values[try await choose(title, message, values.map(shown))]
    }, read: { text in try await all().first { shown($0) == text } })
}
/// An entity is known by its identifier or its title.
private func entity<E: AppEntity>(_ type: E.Type) -> Asking<E> {
    func suggested() async throws -> [E] { Array(_apx: try await E.defaultQuery.suggestedEntities()) }
    return Asking(ask: { title, message in
        let values = try await suggested()
        if values.isEmpty, let query = E.defaultQuery as? any EntityStringQuery {
            let found: [E] = try await matches(query, try await answer(title, message, 0))
            guard !found.isEmpty else { throw AppIntentError(.message("Nothing was found.")) }
            return found.count == 1 ? found[0] : found[try await choose(title, message, found.map(shown))]
        }
        guard !values.isEmpty else { throw AppIntentError(.message("There is nothing to choose from.")) }
        return values[try await choose(title, message, values.map(shown))]
    }, read: { text in
        if let id = E.ID.entityIdentifier(for: text), let e = try await E.defaultQuery.entities(for: [id]).first { return e }
        if let e = try await suggested().first(where: { shown($0) == text }) { return e }
        if let query = E.defaultQuery as? any EntityStringQuery { return try await (matches(query, text) as [E]).first }
        return nil
    })
}
private func matches<Q: EntityStringQuery, E>(_ query: Q, _ text: String) async throws -> [E] { Array(_apx: try await query.entities(matching: text)) }
extension Array {
    init(_apx collection: Any) { self = collection as? [Element] ?? (collection as? any Sequence)?.compactMap { $0 as? Element } ?? [] }
}
private func cases<E: AppEnum>(_ type: E.Type, _ values: [E]) -> Asking<E> {
    let all = values.isEmpty ? Array(E.allCases) : values
    return Asking(ask: { title, message in all[try await choose(title, message, all.map(shown))] },
                  read: { text in all.first { String($0.rawValue) == text || shown($0) == text } })
}

extension IntentParameter where Value.ValueType == String {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, inputOptions: String.IntentInputOptions? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, text(inputOptions))
    }
    public convenience init<P: DynamicOptionsProvider>(title: LocalizedStringResource, description: LocalizedStringResource? = nil, inputOptions: String.IntentInputOptions? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            optionsProvider: P) where P.DefaultValue.ValueType == String {
        self.init(title, description, nil, requestValueDialog, options(optionsProvider))
    }
    public convenience init<Spec: ResolverSpecification>(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, inputOptions: String.IntentInputOptions? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            @ResolverSpecificationBuilder<Value> resolvers: () -> Spec) {
        self.init(title, description, value, requestValueDialog, text(inputOptions), Array(resolvers()))
    }
}
extension IntentParameter where Value.ValueType == Bool {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, displayName: Bool.IntentDisplayName? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        let no = displayName.map { String(localized: $0.no) } ?? "No", yes = displayName.map { String(localized: $0.yes) } ?? "Yes"
        self.init(title, description, value, requestValueDialog, Asking(ask: { try await choose($0, $1, [yes, no]) == 0 }, read: { t in
            ["true", "yes", "on", "1", yes.lowercased()].contains(t.lowercased()) ? true : ["false", "no", "off", "0", no.lowercased()].contains(t.lowercased()) ? false : nil
        }))
    }
    public convenience init<Spec: ResolverSpecification>(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, displayName: Bool.IntentDisplayName? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            @ResolverSpecificationBuilder<Value> resolvers: () -> Spec) {
        let no = displayName.map { String(localized: $0.no) } ?? "No", yes = displayName.map { String(localized: $0.yes) } ?? "Yes"
        self.init(title, description, value, requestValueDialog, Asking(ask: { try await choose($0, $1, [yes, no]) == 0 }, read: { t in
            ["true", "yes", "on", "1", yes.lowercased()].contains(t.lowercased()) ? true : ["false", "no", "off", "0", no.lowercased()].contains(t.lowercased()) ? false : nil
        }), Array(resolvers()))
    }
}
extension IntentParameter where Value.ValueType == Int {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, controlStyle: _const IntControlStyle = .stepper,
                            inclusiveRange: _const (lowerBound: Int, upperBound: Int)? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, number(2, inclusiveRange.map { $0.lowerBound...$0.upperBound }))
    }
    public convenience init<Spec: ResolverSpecification>(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, controlStyle: _const IntControlStyle = .stepper,
                            inclusiveRange: _const (lowerBound: Int, upperBound: Int)? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            @ResolverSpecificationBuilder<Value> resolvers: () -> Spec) {
        let r = inclusiveRange.map { $0.lowerBound...$0.upperBound }
        self.init(title, description, value, requestValueDialog, number(2, r), Array(resolvers()), r.map { range in { v in (v as? Int).map(range.contains) ?? true } })
    }
}
extension IntentParameter where Value.ValueType == Double {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, controlStyle: _const DoubleControlStyle = .stepper,
                            inclusiveRange: _const (lowerBound: Double, upperBound: Double)? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, number(8, inclusiveRange.map { $0.lowerBound...$0.upperBound }))
    }
    public convenience init<Spec: ResolverSpecification>(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, controlStyle: _const DoubleControlStyle = .stepper,
                            inclusiveRange: _const (lowerBound: Double, upperBound: Double)? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            @ResolverSpecificationBuilder<Value> resolvers: () -> Spec) {
        let r = inclusiveRange.map { $0.lowerBound...$0.upperBound }
        self.init(title, description, value, requestValueDialog, number(8, r), Array(resolvers()), r.map { range in { v in (v as? Double).map(range.contains) ?? true } })
    }
}
extension IntentParameter where Value.ValueType == Date {
    public enum DateKind { case date, dateTime, time }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default value: Value.UnwrappedType? = nil, kind: _const DateKind = .dateTime,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        func read(_ text: String) -> Date? {
            if let d = try? Date(text, strategy: .iso8601) { return d }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd", "HH:mm"] {
                f.dateFormat = format
                f.defaultDate = format == "HH:mm" ? Calendar.current.startOfDay(for: Date()) : nil
                if let d = f.date(from: text) { return d }
            }
            return nil
        }
        let form = kind == .date ? "2024-12-31" : kind == .time ? "18:30" : "2024-12-31 18:30"
        // A device has a picker for it.
        self.init(title, description, value, requestValueDialog, Asking(ask: { title, message in
            while true { if let d = read(try await answer(title, (message.map { $0 + "\n" } ?? "") + "As in \(form)", 2)) { return d } }
        }, read: read))
    }
}
extension IntentParameter where Value.ValueType == URL {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default value: Value.UnwrappedType? = nil,
                            requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, Asking(ask: { title, message in
            while true { if let u = URL(string: try await answer(title, message, 3)), u.scheme != nil { return u } }
        }, read: { URL(string: $0) }))
    }
}
extension IntentParameter where Value.ValueType: AppEntity {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, requestValueDialog: IntentDialog? = nil,
                            requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, entity(Value.ValueType.self))
    }
    // Earlier callers did not require the default entity to be a constant.
    @_disfavoredOverload
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: Value.UnwrappedType? = nil, requestValueDialog: IntentDialog? = nil,
                            requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default) {
        self.init(title, description, value, requestValueDialog, entity(Value.ValueType.self))
    }
}
extension IntentParameter where Value.ValueType: AppEnum {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil,
                            default value: _const Value.UnwrappedType? = nil, requestValueDialog: IntentDialog? = nil,
                            requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: _const InputConnectionBehavior = .default,
                            supportedValues: [Value.ValueType] = []) {
        self.init(title, description, value, requestValueDialog, cases(Value.ValueType.self, supportedValues))
    }
}

/// A property of an entity that intents and shortcuts can read.
@propertyWrapper
public final class EntityProperty<Value: _IntentValue & Sendable>: AnyIntentValue, @unchecked Sendable {
    public let title: LocalizedStringResource
    private var value: Value?
    init(_ title: LocalizedStringResource) { self.title = title }
    public var projectedValue: EntityProperty<Value> { self }
    public var wrappedValue: Value {
        get {
            guard let value else { fatalError("AppIntents: the property \(String(localized: title)) has no value") }
            return value
        }
        set { value = newValue }
    }
    public var isOptional: Bool { Value.self is any ExpressibleByNilLiteral.Type }
}
extension EntityProperty: CustomStringConvertible {
    public var description: String { "\(String(localized: title)): \(value.map(shown) ?? "no value")" }
}
/// UNDOCUMENTED: what is written, as the page has no condition for the type of the value. Here the value itself, where its type can be written; a property that
/// has none is null. What is read has no title: it is the entity's to know.
extension EntityProperty: Codable {
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        guard let value else { return try c.encodeNil() }
        guard let known = value as? any Encodable else {
            throw EncodingError.invalidValue(value, .init(codingPath: encoder.codingPath, debugDescription: "\(Value.self) cannot be encoded"))
        }
        try c.encode(known)
    }
    public convenience init(from decoder: any Decoder) throws {
        self.init("")
        let c = try decoder.singleValueContainer()
        guard let type = Value.self as? any Decodable.Type else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "\(Value.self) cannot be decoded")
        }
        if !c.decodeNil() || isOptional { value = try c.decode(type) as? Value }
    }
}
extension AppEntity { public typealias Property<Value: _IntentValue & Sendable> = EntityProperty<Value> }
extension EntityProperty where Value.ValueType == String { public convenience init(title: LocalizedStringResource) { self.init(title) } }
extension EntityProperty where Value.ValueType == Bool { public convenience init(title: LocalizedStringResource) { self.init(title) } }
extension EntityProperty where Value.ValueType == Int { public convenience init(title: LocalizedStringResource) { self.init(title) } }
extension EntityProperty where Value.ValueType == Double { public convenience init(title: LocalizedStringResource) { self.init(title) } }
extension EntityProperty where Value.ValueType == Date { public convenience init(title: LocalizedStringResource) { self.init(title) } }
extension EntityProperty where Value.ValueType == URL { public convenience init(title: LocalizedStringResource) { self.init(title) } }

// Built-in parameter resolvers and ResolverSpecificationBuilder for App Intents.
import Foundation

public protocol RangeCheckingResolver: Resolver {
    func checkParameterRangeContains(value: Output, context: IntentParameterContext<Output>) -> Bool
}
extension RangeCheckingResolver {
    public func checkParameterRangeContains(value: Output, context: IntentParameterContext<Output>) -> Bool {
        context.parameter.containsInRange(value)
    }
}

/// Concrete specification built by `ResolverSpecificationBuilder`.
public struct _AnyResolverBox: Hashable, @unchecked Sendable {
    let resolver: any Resolver
    init(_ resolver: any Resolver) { self.resolver = resolver }
    public static func == (a: Self, b: Self) -> Bool {
        func same<R: Resolver>(_ x: R, _ y: any Resolver) -> Bool { (y as? R) == x }
        return same(a.resolver, b.resolver)
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(type(of: resolver)))
        resolver.hash(into: &hasher)
    }
}

public struct BuiltResolverSpecification<Property: _IntentValue>: ResolverSpecification {
    let items: [_AnyResolverBox]
    public init(_ resolvers: [any Resolver] = []) { self.items = resolvers.map(_AnyResolverBox.init) }
    public func makeIterator() -> IndexingIterator<[any Resolver]> { items.map(\.resolver).makeIterator() }
}

@resultBuilder
public enum ResolverSpecificationBuilder<Property: _IntentValue> {
    public static func buildBlock(_ components: BuiltResolverSpecification<Property>...) -> BuiltResolverSpecification<Property> {
        BuiltResolverSpecification(components.flatMap { $0.items.map(\.resolver) })
    }
    public static func buildExpression<R: Resolver>(_ expression: R) -> BuiltResolverSpecification<Property> {
        BuiltResolverSpecification([expression])
    }
    public static func buildOptional(_ component: BuiltResolverSpecification<Property>?) -> BuiltResolverSpecification<Property> {
        component ?? BuiltResolverSpecification()
    }
    public static func buildEither(first component: BuiltResolverSpecification<Property>) -> BuiltResolverSpecification<Property> { component }
    public static func buildEither(second component: BuiltResolverSpecification<Property>) -> BuiltResolverSpecification<Property> { component }
    public static func buildArray(_ components: [BuiltResolverSpecification<Property>]) -> BuiltResolverSpecification<Property> {
        BuiltResolverSpecification(components.flatMap { $0.items.map(\.resolver) })
    }
}

public struct IntFromDoubleResolver: RangeCheckingResolver {
    public init() {}
    public func resolve(from input: Double, context: IntentParameterContext<Int>) async throws -> Int? {
        guard input.isFinite else { return nil }
        let value = Int(input.rounded())
        return checkParameterRangeContains(value: value, context: context) ? value : nil
    }
}

public struct IntFromStringResolver: RangeCheckingResolver {
    public let radix: Int
    public init(radix: Int = 10) { self.radix = radix }
    public func resolve(from input: String, context: IntentParameterContext<Int>) async throws -> Int? {
        guard let value = Int(input.trimmingCharacters(in: .whitespacesAndNewlines), radix: radix) else { return nil }
        return checkParameterRangeContains(value: value, context: context) ? value : nil
    }
}

public struct DoubleFromIntResolver: RangeCheckingResolver {
    public init() {}
    public func resolve(from input: Int, context: IntentParameterContext<Double>) async throws -> Double? {
        let value = Double(input)
        return checkParameterRangeContains(value: value, context: context) ? value : nil
    }
}

public struct DoubleFromStringResolver: RangeCheckingResolver {
    public init() {}
    public func resolve(from input: String, context: IntentParameterContext<Double>) async throws -> Double? {
        guard let value = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else { return nil }
        return checkParameterRangeContains(value: value, context: context) ? value : nil
    }
}

public struct StringFromDoubleResolver: Resolver {
    public init() {}
    public func resolve(from input: Double, context: IntentParameterContext<String>) async throws -> String? {
        String(input)
    }
}

public struct StringFromIntResolver<Input: _IntentValue, Output: _IntentValue & Sendable>: Resolver where Output.ValueType == String {
    public init() {}
    public func resolve(from input: Input, context: IntentParameterContext<Output>) async throws -> Output? {
        String(describing: input) as? Output
    }
}

public struct BoolFromStringResolver: Resolver {
    public init() {}
    public func resolve(from input: String, context: IntentParameterContext<Bool>) async throws -> Bool? {
        switch input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "on", "1": return true
        case "false", "no", "off", "0": return false
        default: return nil
        }
    }
}

public struct URLFromStringResolver: Resolver {
    public init() {}
    public func resolve(from input: String, context: IntentParameterContext<URL>) async throws -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else { return nil }
        return url
    }
}

/// Runs a parameter's resolvers against an arbitrary input value.
func runResolver<R: Resolver, Value: _IntentValue & Sendable>(_ resolver: R, input: Any, parameter: IntentParameter<Value>) async throws -> Value? {
    guard let typedInput = input as? R.Input else { return nil }
    if R.Output.self == Value.self {
        let ctx = IntentParameterContext<R.Output>(parameter: unsafeDowncast(parameter, to: IntentParameter<R.Output>.self))
        return try await resolver.resolve(from: typedInput, context: ctx) as? Value
    }
    if R.Output.self == Value.ValueType.self {
        let rangeCheck: (R.Output) -> Bool = { out in
            guard let v = out as? Value else { return true }
            return parameter.containsInRange(v)
        }
        let box = IntentParameter<R.Output>(parameter.title, parameter.description, nil, nil, nil, [], rangeCheck)
        let ctx = IntentParameterContext<R.Output>(parameter: box, isOptional: parameter.isOptional)
        return try await resolver.resolve(from: typedInput, context: ctx) as? Value
    }
    return nil
}

// Reading URLs from text, by the documentation of URL.ParseStrategy: which components have to be there, and what stands for one that is not.
import _StringProcessing

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL {
    public struct ParseStrategy: Foundation.ParseStrategy, Codable, Hashable, Sendable {
        /// What to do about a component that the text has not.
        public enum ComponentParseStrategy<Component: Codable & Hashable & Sendable>: Codable, Hashable, Sendable, CustomStringConvertible {
            case required
            case optional
            case defaultValue(Component)
            public var description: String {
                switch self {
                case .required: "required"
                case .optional: "optional"
                case .defaultValue(let c): "defaultValue(\(c))"
                }
            }
            /// The value to use, nil for none; throws without one that is required.
            func value(_ found: Component?) throws -> Component? {
                if let found { return found }
                switch self {
                case .required: throw CocoaError(.formatting)
                case .optional: return nil
                case .defaultValue(let c): return c
                }
            }
        }
        var scheme: ComponentParseStrategy<String>, user: ComponentParseStrategy<String>, password: ComponentParseStrategy<String>, host: ComponentParseStrategy<String>
        var port: ComponentParseStrategy<Int>, path: ComponentParseStrategy<String>, query: ComponentParseStrategy<String>, fragment: ComponentParseStrategy<String>
        public init(scheme: ComponentParseStrategy<String> = .required, user: ComponentParseStrategy<String> = .optional, password: ComponentParseStrategy<String> = .optional,
                    host: ComponentParseStrategy<String> = .required, port: ComponentParseStrategy<Int> = .optional, path: ComponentParseStrategy<String> = .optional,
                    query: ComponentParseStrategy<String> = .optional, fragment: ComponentParseStrategy<String> = .optional) {
            (self.scheme, self.user, self.password, self.host) = (scheme, user, password, host)
            (self.port, self.path, self.query, self.fragment) = (port, path, query, fragment)
        }

        public func parse(_ value: String) throws -> URL {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            var url = URLComponents(string: text) ?? URLComponents()
            // Without its scheme a host reads as a path: "example.com/a", and with a port as a scheme: "example.com:80".
            if url.host == nil, case .defaultValue = scheme, let other = URLComponents(string: "//" + text), other.host?.isEmpty == false { url = other }
            func some(_ s: String?) -> String? { s?.isEmpty == false ? s : nil }
            do {
                url.scheme = try scheme.value(some(url.scheme))
                url.host = try host.value(some(url.host))
                url.user = try user.value(url.user)
                url.password = try password.value(url.password)
                url.port = try port.value(url.port)
                url.path = try path.value(some(url.path)) ?? ""
                url.query = try query.value(url.query)
                url.fragment = try fragment.value(url.fragment)
                if let made = url.url { return made }
            } catch {}
            throw CocoaError(CocoaError.formatting, userInfo: [NSDebugDescriptionErrorKey: "Cannot parse \(value). String should adhere to the preferred format, such as \(self.example)."])
        }
        private var example: String {
            var out = "https://www.example.com"
            if case .required = port { out += ":8080" }
            if case .required = path { out += "/path" }
            if case .required = query { out += "?name=value" }
            if case .required = fragment { out += "#fragment" }
            return out
        }

        private func with(_ change: (inout Self) -> Void) -> Self { var s = self; change(&s); return s }
        public func scheme(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.scheme = strategy } }
        public func user(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.user = strategy } }
        public func password(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.password = strategy } }
        public func host(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.host = strategy } }
        public func port(_ strategy: ComponentParseStrategy<Int> = .required) -> Self { with { $0.port = strategy } }
        public func path(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.path = strategy } }
        public func query(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.query = strategy } }
        public func fragment(_ strategy: ComponentParseStrategy<String> = .required) -> Self { with { $0.fragment = strategy } }
    }

    public init<T: Foundation.ParseStrategy>(_ value: T.ParseInput, strategy: T) throws where T.ParseOutput == URL { self = try strategy.parse(value) }
    public init(_ value: String, strategy: ParseStrategy) throws { self = try strategy.parse(value) }
}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL.FormatStyle: ParseableFormatStyle {
    public var parseStrategy: URL.ParseStrategy { .init() }
}
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension ParseStrategy where Self == URL.ParseStrategy {
    public static var url: Self { .init() }
}
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension ParseableFormatStyle where Self == URL.FormatStyle {
    public static var url: Self { .init() }
}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL.ParseStrategy: CustomConsumingRegexComponent {
    public typealias RegexOutput = URL
    public func consuming(_ input: String, startingAt index: String.Index, in bounds: Range<String.Index>) throws -> (upperBound: String.Index, output: URL)? {
        let end = input[index..<bounds.upperBound].firstIndex { $0.isWhitespace || "<>\"{}|\\^`".contains($0) } ?? bounds.upperBound
        guard index < end, let url = try? parse(String(input[index..<end])) else { return nil }
        return (end, url)
    }
}
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension RegexComponent where Self == URL.ParseStrategy {
    public static func url(scheme: URL.ParseStrategy.ComponentParseStrategy<String> = .required, user: URL.ParseStrategy.ComponentParseStrategy<String> = .optional,
                           password: URL.ParseStrategy.ComponentParseStrategy<String> = .optional, host: URL.ParseStrategy.ComponentParseStrategy<String> = .required,
                           port: URL.ParseStrategy.ComponentParseStrategy<Int> = .optional, path: URL.ParseStrategy.ComponentParseStrategy<String> = .optional,
                           query: URL.ParseStrategy.ComponentParseStrategy<String> = .optional, fragment: URL.ParseStrategy.ComponentParseStrategy<String> = .optional) -> Self {
        .init(scheme: scheme, user: user, password: password, host: host, port: port, path: path, query: query, fragment: fragment)
    }
}

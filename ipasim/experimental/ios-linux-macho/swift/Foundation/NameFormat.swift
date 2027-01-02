// PersonNameComponents.FormatStyle and URL.FormatStyle, from Apple's documentation.

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension PersonNameComponents {
    public struct FormatStyle: Foundation.FormatStyle, Sendable {
        public enum Style: Int, Codable, Hashable, Sendable { case short, medium, long, abbreviated }
        public var style: Style
        public var locale: Locale
        public init(style: Style = .medium, locale: Locale = .autoupdatingCurrent) { (self.style, self.locale) = (style, locale) }

        public func format(_ value: PersonNameComponents) -> String {
            let formatter = PersonNameComponentsFormatter()
            formatter.style = switch style {
            case .short: .short
            case .medium: .medium
            case .long: .long
            case .abbreviated: .abbreviated
            }
            return formatter.string(from: value)
        }
        public func locale(_ locale: Locale) -> FormatStyle { FormatStyle(style: style, locale: locale) }
    }
    public struct ParseStrategy: Foundation.ParseStrategy, Sendable {
        public init() {}
        public func parse(_ value: String) throws -> PersonNameComponents {
            guard let name = PersonNameComponentsFormatter().personNameComponents(from: value) else {
                throw CocoaError(.formatting, userInfo: [NSDebugDescriptionErrorKey: "Cannot parse \(value) as a name"])
            }
            return name
        }
    }
    public func formatted() -> String { FormatStyle().format(self) }
    public func formatted<S>(_ style: S) -> S.FormatOutput where S: Foundation.FormatStyle, S.FormatInput == PersonNameComponents { style.format(self) }
    public init(_ value: String) throws { self = try ParseStrategy().parse(value) }
    public init<S>(_ value: S.ParseInput, strategy: S) throws where S: Foundation.ParseStrategy, S.ParseOutput == PersonNameComponents { self = try strategy.parse(value) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension PersonNameComponents.FormatStyle: ParseableFormatStyle {
    public var parseStrategy: PersonNameComponents.ParseStrategy { .init() }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == PersonNameComponents.FormatStyle {
    public static func name(style: PersonNameComponents.FormatStyle.Style) -> Self { .init(style: style) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension ParseStrategy where Self == PersonNameComponents.ParseStrategy {
    public static var name: Self { .init() }
}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL {
    public struct FormatStyle: Foundation.FormatStyle, Sendable {
        public struct ComponentDisplayOption: Codable, Hashable, Sendable, CustomStringConvertible {
            enum Rule: Codable, Hashable { case always, never, omitIfHTTPFamily }
            var rule: Rule
            var component: Component?
            var values: Set<String> = []
            public static let always = Self(rule: .always), never = Self(rule: .never), omitIfHTTPFamily = Self(rule: .omitIfHTTPFamily)
            public static func displayWhen(_ component: Component, matches values: Set<String>) -> Self { Self(rule: .always, component: component, values: values) }
            public static func omitWhen(_ component: Component, matches values: Set<String>) -> Self { Self(rule: .never, component: component, values: values) }
            public var description: String {
                switch (rule, component) {
                case (.omitIfHTTPFamily, _): "omitIfHTTPFamily"
                case (let r, nil): r == .always ? "always" : "never"
                case (let r, let c?): "\(r == .always ? "displayWhen" : "omitWhen")(\(c), matches: \(values.sorted()))"
                }
            }
            func shows(in url: URLComponents) -> Bool {
                switch (rule, component) {
                case (.omitIfHTTPFamily, _): !["http", "https"].contains(url.scheme?.lowercased())
                case (let r, nil): r == .always
                case (let r, let c?): (c.value(in: url).map(values.contains) ?? false) == (r == .always)
                }
            }
        }
        public struct HostDisplayOption: Codable, Hashable, Sendable, CustomStringConvertible {
            var option = ComponentDisplayOption.always
            var omitsSubdomains: Set<String> = [], omitsMultiLevel = false
            public static let always = Self(), never = Self(option: .never), omitIfHTTPFamily = Self(option: .omitIfHTTPFamily)
            public static func omitSpecificSubdomains(_ subdomains: Set<String> = Set(), includeMultiLevelSubdomains: Bool = false) -> Self {
                Self(omitsSubdomains: subdomains, omitsMultiLevel: includeMultiLevelSubdomains)
            }
            public static func displayWhen(_ component: Component, matches values: Set<String>) -> Self { Self(option: .displayWhen(component, matches: values)) }
            public static func omitWhen(_ component: Component, matches values: Set<String>) -> Self { Self(option: .omitWhen(component, matches: values)) }
            public var description: String { omitsSubdomains.isEmpty && !omitsMultiLevel ? "\(option)" : "omitSpecificSubdomains(\(omitsSubdomains.sorted()))" }
            func shown(_ url: URLComponents) -> String? {
                guard option.shows(in: url), let host = url.host else { return nil }
                var labels = host.split(separator: ".")
                if labels.count > 2, omitsSubdomains.contains(String(labels[0])) { labels.removeFirst() }
                if omitsMultiLevel, labels.count > 2 { labels.removeFirst(labels.count - 2) }
                return labels.joined(separator: ".")
            }
        }
        public enum Component: Int, Codable, Hashable, Sendable {
            case scheme, user, password, host, port, path, query, fragment
            func value(in url: URLComponents) -> String? {
                switch self {
                case .scheme: url.scheme
                case .user: url.user
                case .password: url.password
                case .host: url.host
                case .port: url.port.map(String.init)
                case .path: url.path
                case .query: url.query
                case .fragment: url.fragment
                }
            }
        }
        var scheme: ComponentDisplayOption, user: ComponentDisplayOption, password: ComponentDisplayOption, host: HostDisplayOption
        var port: ComponentDisplayOption, path: ComponentDisplayOption, query: ComponentDisplayOption, fragment: ComponentDisplayOption
        public init(scheme: ComponentDisplayOption = .always, user: ComponentDisplayOption = .never, password: ComponentDisplayOption = .never, host: HostDisplayOption = .always,
                    port: ComponentDisplayOption = .omitIfHTTPFamily, path: ComponentDisplayOption = .always, query: ComponentDisplayOption = .never, fragment: ComponentDisplayOption = .never) {
            (self.scheme, self.user, self.password, self.host) = (scheme, user, password, host)
            (self.port, self.path, self.query, self.fragment) = (port, path, query, fragment)
        }

        public func format(_ value: URL) -> String {
            guard let url = URLComponents(url: value, resolvingAgainstBaseURL: true) else { return value.absoluteString }
            var out = ""
            if scheme.shows(in: url), let s = url.scheme { out += s + (url.host == nil ? ":" : "://") }
            if user.shows(in: url), let u = url.user { out += u + (password.shows(in: url) ? url.password.map { ":" + $0 } ?? "" : "") + "@" }
            out += host.shown(url) ?? ""
            if port.shows(in: url), let p = url.port { out += ":\(p)" }
            // The path of a page's root says nothing after a host.
            if path.shows(in: url), !(url.path == "/" && !out.isEmpty) { out += url.path }
            if query.shows(in: url), let q = url.query { out += "?" + q }
            if fragment.shows(in: url), let f = url.fragment { out += "#" + f }
            return out
        }
        private func with(_ change: (inout Self) -> Void) -> Self { var s = self; change(&s); return s }
        public func scheme(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.scheme = strategy } }
        public func user(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.user = strategy } }
        public func password(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.password = strategy } }
        public func host(_ strategy: HostDisplayOption = .always) -> Self { with { $0.host = strategy } }
        public func port(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.port = strategy } }
        public func path(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.path = strategy } }
        public func query(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.query = strategy } }
        public func fragment(_ strategy: ComponentDisplayOption = .always) -> Self { with { $0.fragment = strategy } }
    }
    public func formatted() -> String { FormatStyle().format(self) }
    public func formatted<F: Foundation.FormatStyle>(_ style: F) -> F.FormatOutput where F.FormatInput == URL { style.format(self) }
}
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension FormatStyle where Self == URL.FormatStyle {
    public static var url: Self { .init() }
}

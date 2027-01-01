// Strings looked up in an app's tables by what was interpolated into them, written from Apple's documentation of
// String.LocalizationValue, LocalizedStringResource and the initializers with `localized:`.
internal import _ForSwiftFoundation

/// A value that a format has a specifier of its own for.
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
public protocol _FormatSpecifiable: Equatable, Sendable {
    associatedtype _Arg: CVarArg
    var _arg: _Arg { get }
    var _specifier: String { get }
}
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Int: _FormatSpecifiable { public var _arg: Int64 { Int64(self) }; public var _specifier: String { "%lld" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Int8: _FormatSpecifiable { public var _arg: Int32 { Int32(self) }; public var _specifier: String { "%d" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Int16: _FormatSpecifiable { public var _arg: Int32 { Int32(self) }; public var _specifier: String { "%d" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Int32: _FormatSpecifiable { public var _arg: Int32 { self }; public var _specifier: String { "%d" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Int64: _FormatSpecifiable { public var _arg: Int64 { self }; public var _specifier: String { "%lld" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension UInt: _FormatSpecifiable { public var _arg: UInt64 { UInt64(self) }; public var _specifier: String { "%llu" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension UInt8: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) }; public var _specifier: String { "%u" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension UInt16: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) }; public var _specifier: String { "%u" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension UInt32: _FormatSpecifiable { public var _arg: UInt32 { self }; public var _specifier: String { "%u" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension UInt64: _FormatSpecifiable { public var _arg: UInt64 { self }; public var _specifier: String { "%llu" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Float: _FormatSpecifiable { public var _arg: Float { self }; public var _specifier: String { "%f" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension Double: _FormatSpecifiable { public var _arg: Double { self }; public var _specifier: String { "%lf" } }
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *) extension CGFloat: _FormatSpecifiable { public var _arg: CGFloat { self }; public var _specifier: String { "%lf" } }

enum FormatArgument: Equatable, Codable, Sendable {
    case int(Int64), uint(UInt64), int32(Int32), uint32(UInt32), double(Double), float(Float)
    case string(String), attributed(AttributedString), resource(LocalizedStringResource), placeholder

    init(_ value: any CVarArg) {
        switch value {
        case let v as Int64: self = .int(v)
        case let v as UInt64: self = .uint(v)
        case let v as Int32: self = .int32(v)
        case let v as UInt32: self = .uint32(v)
        case let v as Float: self = .float(v)
        case let v as Double: self = .double(v)
        case let v as CGFloat: self = .double(Double(v))
        case let v as Int: self = .int(Int64(v))
        case let v as UInt: self = .uint(UInt64(v))
        default: self = .string("\(value)")
        }
    }
    func value(_ locale: Locale) -> any CVarArg {
        switch self {
        case .int(let v): return v
        case .uint(let v): return v
        case .int32(let v): return v
        case .uint32(let v): return v
        case .double(let v): return v
        case .float(let v): return v
        case .string(let v): return v as NSString
        case .attributed(let v): return String(v.characters) as NSString
        case .resource(var r):
            r.locale = locale
            return String(localized: r) as NSString
        case .placeholder: return 0 as Int64
        }
    }
}

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension String {
    /// A key with what goes into its translation: "Hello \(name)" is "Hello %@" and a name.
    public struct LocalizationValue: Equatable, ExpressibleByStringInterpolation, Codable, Sendable {
        var key: String
        var arguments: [FormatArgument]

        public init(_ value: String) { key = value; arguments = [] }
        public init(stringLiteral value: String) { key = value; arguments = [] }
        public init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; arguments = stringInterpolation.arguments }

        /// What a value that is given later will be.
        @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
        public enum Placeholder: Codable, Hashable, Sendable {
            case int, uint, float, double, object
            var specifier: String {
                switch self {
                case .int: return "%lld"
                case .uint: return "%llu"
                case .float: return "%f"
                case .double: return "%lf"
                case .object: return "%@"
                }
            }
        }

        public struct StringInterpolation: StringInterpolationProtocol, Sendable {
            public typealias StringLiteralType = String
            var key = ""
            var arguments: [FormatArgument] = []

            public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + 2 * interpolationCount) }
            public mutating func appendLiteral(_ literal: String) { key += literal.replacingOccurrences(of: "%", with: "%%") }
            private mutating func append(_ specifier: String, _ argument: FormatArgument) { key += specifier; arguments.append(argument) }

            public mutating func appendInterpolation(_ string: String) { append("%@", .string(string)) }
            public mutating func appendInterpolation(_ substring: Substring) { append("%@", .string(String(substring))) }
            public mutating func appendInterpolation(_ attributedString: AttributedString) { append("%@", .attributed(attributedString)) }
            public mutating func appendInterpolation(_ attributedSubstring: AttributedSubstring) { append("%@", .attributed(AttributedString(attributedSubstring))) }
            @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
            public mutating func appendInterpolation(_ resource: LocalizedStringResource) { append("%@", .resource(resource)) }
            public mutating func appendInterpolation<Subject>(_ subject: Subject, formatter: Formatter? = nil) where Subject: ReferenceConvertible {
                append("%@", .string(text(of: subject, formatter)))
            }
            public mutating func appendInterpolation<Subject>(_ subject: Subject, formatter: Formatter? = nil) where Subject: NSObject {
                append("%@", .string(formatter?.string(for: subject) ?? subject.description))
            }
            public mutating func appendInterpolation<T>(_ value: T) where T: _FormatSpecifiable { append(value._specifier, FormatArgument(value._arg)) }
            public mutating func appendInterpolation<T>(_ value: T, specifier: String) where T: _FormatSpecifiable { append(specifier, FormatArgument(value._arg)) }
            public mutating func appendInterpolation<F>(_ input: F.FormatInput, format: F) where F: FormatStyle, F.FormatInput: Equatable, F.FormatOutput == String { append("%@", .string(format.format(input))) }
            public mutating func appendInterpolation<F>(_ input: F.FormatInput, format: F) where F: FormatStyle, F.FormatInput: Equatable, F.FormatOutput == AttributedString { append("%@", .attributed(format.format(input))) }
            @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
            public mutating func appendInterpolation(placeholder: Placeholder) { append(placeholder.specifier, .placeholder) }
            @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
            public mutating func appendInterpolation(placeholder: Placeholder, specifier: String) { append(specifier, .placeholder) }
        }
    }

    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public struct LocalizationOptions: @unchecked Sendable {
        /// What stands for the placeholders, in their order.
        public var replacements: [any CVarArg]?
        public init() {}
    }

    public init(localized keyAndValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = Lookup(keyAndValue.key, keyAndValue, table, bundle, locale).string()
    }
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = Lookup("\(key)", defaultValue, table, bundle, locale).string()
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized keyAndValue: String.LocalizationValue, options: String.LocalizationOptions, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = Lookup(keyAndValue.key, keyAndValue, table, bundle, locale, options.replacements).string()
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, options: String.LocalizationOptions, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = Lookup("\(key)", defaultValue, table, bundle, locale, options.replacements).string()
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized resource: LocalizedStringResource) { self = Lookup(resource).string() }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized resource: LocalizedStringResource, options: String.LocalizationOptions) { self = Lookup(resource, options.replacements).string() }
}

/// A key, its translation in the app's language, and the arguments.
private struct Lookup {
    let format: Any  // an NSString, which keeps the plural forms of a stringsdict
    let arguments: [FormatArgument]
    let values: [any CVarArg]
    let locale: Locale

    init(_ key: String, _ value: String.LocalizationValue, _ table: String?, _ bundle: Bundle?, _ locale: Locale, _ replacements: [any CVarArg]? = nil) {
        format = (bundle ?? .main)._apxLocalizedString(forKey: key, value: value.key, table: table)
        self.locale = locale
        var next = replacements?.makeIterator()
        arguments = value.arguments.map { a in a == .placeholder ? next?.next().map(FormatArgument.init) ?? a : a }
        values = arguments.map { $0.value(locale) }
    }
    init(_ r: LocalizedStringResource, _ replacements: [any CVarArg]? = nil) { self.init(r.key, r.defaultValue, r.table, r.bundle.bundle, r.locale, replacements) }

    func string() -> String {
        guard !values.isEmpty else { return format as! String }
        return withVaList(values) { NSString._apxString(withFormat: format, locale: locale, arguments: $0) }
    }

    func attributed(_ index: Bool) throws -> AttributedString {
        let text = try unagreed(index)
        return text.runs.contains { $0.inflect != nil } ? text.agreed(locale.language.languageCode?.identifier ?? "en") : text
    }
    private func unagreed(_ index: Bool) throws -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: true, interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard !values.isEmpty else { return try AttributedString(markdown: format as! String, options: options) }
        if NSString._apxIsPlural(format) { return try AttributedString(markdown: string(), options: options) }
        // The marks are those of the format: what an argument says is taken as it is.
        var text = try AttributedString(markdown: format as! String, options: options), out = AttributedString(), next = 0
        let specifier = /%(?:(?<at>\d+)\$)?[-+ 0#']*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA%]/
        while let match = String(text.characters).firstMatch(of: specifier) {
            let plain = String(text.characters)
            let start = text.characters.index(text.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: match.range.lowerBound))
            let end = text.characters.index(start, offsetBy: plain.distance(from: match.range.lowerBound, to: match.range.upperBound))
            out += text[text.startIndex ..< start]
            let attributes = text[start ..< end].runs.first?.attributes ?? AttributeContainer()
            var piece: AttributedString
            if match.output.0.hasSuffix("%") {
                piece = AttributedString("%")
            } else {
                let i = match.output.at.flatMap { Int($0) }.map { $0 - 1 } ?? next
                next = i + 1
                guard values.indices.contains(i) else { throw CocoaError(.formatting) }
                if case .attributed(let a) = arguments[i] {
                    piece = a
                } else {
                    let one = match.output.at == nil ? String(match.output.0) : "%" + match.output.0.drop { $0 != "$" }.dropFirst()
                    piece = AttributedString(withVaList([values[i]]) { NSString._apxString(withFormat: one, locale: locale, arguments: $0) })
                }
                if index { piece.replacementIndex = i + 1 }
            }
            piece.mergeAttributes(attributes, mergePolicy: .keepCurrent)
            out += piece
            text = AttributedString(text[end...])
        }
        return out + text
    }
}

extension Lookup {
    init(format: Any, _ values: [any CVarArg], _ locale: Locale) {
        self.format = format
        self.locale = locale
        self.values = values
        arguments = values.map(FormatArgument.init)
    }
}
/// For the key of a `Text`, which SwiftUI looks up when it is shown.
@_spi(SwiftUI) public struct _ApxLocalizedFormat {
    private let format: Any
    public init(_ key: String, table: String?, bundle: Bundle) { format = bundle._apxLocalizedString(forKey: key, value: key, table: table) }
    public var string: String { format as! String }
    /// It has forms for numbers, so all values have to go in at once.
    public var isPlural: Bool { NSString._apxIsPlural(format) }
    /// With Markdown, the values as they are. No values: no format either, "100%" stays.
    public func attributed(_ values: [any CVarArg], _ locale: Locale) -> AttributedString {
        let l = Lookup(format: format, values, locale)
        return (try? l.attributed(false)) ?? AttributedString(l.string())
    }
}

/// A string that is looked up where it is shown, which may be another process with another language.
@available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
public struct LocalizedStringResource: Equatable, Codable, CustomLocalizedStringResourceConvertible, ExpressibleByStringInterpolation, Sendable {
    public typealias StringInterpolation = String.LocalizationValue.StringInterpolation

    public enum BundleDescription: @unchecked Sendable {
        case main
        case forClass(AnyClass)
        case atURL(URL)
        var bundle: Bundle {
            switch self {
            case .main: return .main
            case .forClass(let c): return Bundle(for: c)
            case .atURL(let url): return Bundle(url: url) ?? .main
            }
        }
        var url: URL? { if case .main = self { nil } else { bundle.bundleURL } }
    }

    public let key: String
    public let defaultValue: String.LocalizationValue
    public let table: String?
    public var locale: Locale
    public let bundle: BundleDescription

    public init(_ keyAndValue: String.LocalizationValue, table: String? = nil, locale: Locale = .current, bundle: BundleDescription = .main, comment: StaticString? = nil) {
        self.init(key: keyAndValue.key, keyAndValue, table, locale, bundle)
    }
    public init(_ key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil, locale: Locale = .current, bundle: BundleDescription = .main, comment: StaticString? = nil) {
        self.init(key: "\(key)", defaultValue, table, locale, bundle)
    }
    private init(key: String, _ value: String.LocalizationValue, _ table: String?, _ locale: Locale, _ bundle: BundleDescription) {
        self.key = key
        defaultValue = value
        self.table = table
        self.locale = locale
        self.bundle = bundle
    }
    public init(stringLiteral value: String) { self.init(String.LocalizationValue(stringLiteral: value)) }
    public init(stringInterpolation: StringInterpolation) { self.init(String.LocalizationValue(stringInterpolation: stringInterpolation)) }

    public var localizedStringResource: LocalizedStringResource { self }

    public static func == (a: Self, b: Self) -> Bool {
        a.key == b.key && a.defaultValue == b.defaultValue && a.table == b.table && a.locale == b.locale && a.bundle.url == b.bundle.url
    }
    private enum CodingKeys: CodingKey { case key, defaultValue, table, locale, bundleURL }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(key: try c.decode(String.self, forKey: .key), try c.decode(String.LocalizationValue.self, forKey: .defaultValue), try c.decodeIfPresent(String.self, forKey: .table),
                  try c.decode(Locale.self, forKey: .locale), try c.decodeIfPresent(URL.self, forKey: .bundleURL).map { .atURL($0) } ?? .main)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(defaultValue, forKey: .defaultValue)
        try c.encodeIfPresent(table, forKey: .table)
        try c.encode(locale, forKey: .locale)
        try c.encodeIfPresent(bundle.url, forKey: .bundleURL)
    }
}

/// A type whose values have a text for people.
@available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
public protocol CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { get }
}

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension AttributedString {
    public struct FormattingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        /// Marks what an argument became with the argument's number.
        public static let applyReplacementIndexAttribute = FormattingOptions(rawValue: 1)
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public struct LocalizationOptions: @unchecked Sendable {
        public var replacements: [any CVarArg]?
        /// See Inflection.swift.
        public var inflect = false
        public var applyReplacementIndexAttribute = false
        public init() {}
    }

    private init(_ lookup: Lookup, _ index: Bool) {
        self = (try? lookup.attributed(index)) ?? AttributedString(lookup.string())
    }
    public init(localized keyAndValue: String.LocalizationValue, options: FormattingOptions = [], table: String? = nil, bundle: Bundle? = nil, locale: Locale? = nil, comment: StaticString? = nil) {
        self.init(Lookup(keyAndValue.key, keyAndValue, table, bundle, locale ?? .current), options.contains(.applyReplacementIndexAttribute))
    }
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, options: FormattingOptions = [], table: String? = nil, bundle: Bundle? = nil, locale: Locale? = nil, comment: StaticString? = nil) {
        self.init(Lookup("\(key)", defaultValue, table, bundle, locale ?? .current), options.contains(.applyReplacementIndexAttribute))
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized keyAndValue: String.LocalizationValue, options: LocalizationOptions, table: String? = nil, bundle: Bundle? = nil, locale: Locale? = nil, comment: StaticString? = nil) {
        self.init(Lookup(keyAndValue.key, keyAndValue, table, bundle, locale ?? .current, options.replacements), options.applyReplacementIndexAttribute)
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized key: StaticString, defaultValue: String.LocalizationValue, options: LocalizationOptions, table: String? = nil, bundle: Bundle? = nil, locale: Locale? = nil, comment: StaticString? = nil) {
        self.init(Lookup("\(key)", defaultValue, table, bundle, locale ?? .current, options.replacements), options.applyReplacementIndexAttribute)
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized resource: LocalizedStringResource) { self.init(Lookup(resource), false) }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public init(localized resource: LocalizedStringResource, options: LocalizationOptions) {
        self.init(Lookup(resource, options.replacements), options.applyReplacementIndexAttribute)
    }
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public func inflected() -> AttributedString { agreed("en") }
}

/// Apart from the generic function that has the value: the compiler fails when it makes an object of a ReferenceConvertible there.
private func text(of value: Any, _ formatter: Formatter?) -> String { formatter?.string(for: value) ?? String(describing: value) }

// The values of Foundation's attributes that swift-foundation leaves to Apple's framework, after their documentation:
// grammar (Morphology, InflectionRule) and the meaning of Markdown's blocks (PresentationIntent).
internal import _ForSwiftFoundation

/// What is known of a word's grammar.
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
public struct Morphology: Hashable, Codable, Sendable {
    public enum GrammaticalGender: Int, Hashable, Codable, Sendable { case feminine = 1, masculine, neuter }
    public enum PartOfSpeech: Int, Hashable, Codable, Sendable {
        case determiner = 1, pronoun, letter, adverb, particle, adjective, adposition, verb, noun, conjunction, numeral, interjection, preposition, abbreviation
    }
    public enum GrammaticalNumber: Int, Hashable, Codable, Sendable { case singular = 1, zero, plural, pluralTwo, pluralFew, pluralMany }

    public var grammaticalGender: GrammaticalGender?
    public var partOfSpeech: PartOfSpeech?
    public var number: GrammaticalNumber?
    public init() {}
    public var isUnspecified: Bool { grammaticalGender == nil && partOfSpeech == nil && number == nil }
    /// The user's own terms of address: none are set here.
    public static var user: Morphology { Morphology() }
}

/// How a phrase of a localized string is to agree with its surroundings.
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
public enum InflectionRule: Hashable, Codable, Sendable {
    case automatic
    case explicit(Morphology)

    public init(morphology: Morphology) { self = .explicit(morphology) }
    /// English, and of that the number alone: Inflection.swift.
    public static func canInflect(language: String) -> Bool { language == "en" || language.hasPrefix("en-") }
    public static var canInflectPreferredLocalization: Bool { canInflect(language: Bundle.main.preferredLocalizations.first ?? "en") }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let automatic = try? c.decode(Bool.self) {
            guard automatic else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "inflect: false is no rule") }
            self = .automatic
        } else {
            self = .explicit(try c.decode(Morphology.self))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .automatic: try c.encode(true)
        case .explicit(let m): try c.encode(m)
        }
    }
}

/// The blocks of a Markdown document that a text is in, the innermost first.
@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
public struct PresentationIntent: Hashable, Codable, Sendable, CustomDebugStringConvertible {
    public enum Kind: Hashable, Codable, Sendable, CustomDebugStringConvertible {
        case paragraph
        case header(level: Int)
        case orderedList
        case unorderedList
        case listItem(ordinal: Int)
        case codeBlock(languageHint: String?)
        case blockQuote
        case thematicBreak
        case table(columns: [TableColumn])
        case tableHeaderRow
        case tableRow(rowIndex: Int)
        case tableCell(columnIndex: Int)

        public var debugDescription: String {
            switch self {
            case .paragraph: return "paragraph"
            case .header(let level): return "header \(level)"
            case .orderedList: return "orderedList"
            case .unorderedList: return "unorderedList"
            case .listItem(let ordinal): return "listItem \(ordinal)"
            case .codeBlock(let hint): return "codeBlock '\(hint ?? "")'"
            case .blockQuote: return "blockQuote"
            case .thematicBreak: return "thematicBreak"
            case .table(let columns): return "table \(columns)"
            case .tableHeaderRow: return "tableHeaderRow"
            case .tableRow(let row): return "tableRow \(row)"
            case .tableCell(let column): return "tableCell \(column)"
            }
        }
    }
    public struct TableColumn: Hashable, Codable, Sendable {
        public enum Alignment: Int, Hashable, Codable, Sendable { case left, center, right }
        public var alignment: Alignment
        public init(alignment: Alignment) { self.alignment = alignment }
    }
    public struct IntentType: Hashable, Codable, Sendable, CustomDebugStringConvertible {
        public var kind: Kind
        public var identity: Int
        public init(kind: Kind, identity: Int) { self.kind = kind; self.identity = identity }
        public var debugDescription: String { "\(kind) (id \(identity))" }
    }

    public var components: [IntentType]
    public init(types: [IntentType]) { components = types }
    public init(_ kind: Kind, identity: Int, parent: PresentationIntent? = nil) {
        components = [IntentType(kind: kind, identity: identity)] + (parent?.components ?? [])
    }
    public var count: Int { components.count }
    public var indentationLevel: Int {
        components.reduce(0) {
            switch $1.kind {
            case .orderedList, .unorderedList, .blockQuote: return $0 + 1
            default: return $0
            }
        }
    }
    public var debugDescription: String { "[" + components.map(\.debugDescription).joined(separator: ", ") + "]" }
}

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension AttributedString {
    public struct MarkdownParsingOptions: Sendable {
        // UNDOCUMENTED: their raw values. Here numbers in the order of the documentation of the cases.
        /// What of Markdown is read: all of it, or only what formats text within a paragraph.
        public enum InterpretedSyntax: Int, Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }
        public enum FailurePolicy: Int, Sendable { case throwError, returnPartiallyParsedIfPossible }

        public var allowsExtendedAttributes: Bool
        public var interpretedSyntax: InterpretedSyntax
        public var failurePolicy: FailurePolicy
        public var languageCode: String?
        @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
        public var appliesSourcePositionAttributes: Bool {
            get { sourcePositions }
            set { sourcePositions = newValue }
        }
        var sourcePositions = false

        public init(allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full,
                    failurePolicy: FailurePolicy = .throwError, languageCode: String? = nil) {
            self.allowsExtendedAttributes = allowsExtendedAttributes
            self.interpretedSyntax = interpretedSyntax
            self.failurePolicy = failurePolicy
            self.languageCode = languageCode
        }
        @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
        public init(allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full,
                    failurePolicy: FailurePolicy = .throwError, languageCode: String? = nil, appliesSourcePositionAttributes: Bool) {
            self.init(allowsExtendedAttributes: allowsExtendedAttributes, interpretedSyntax: interpretedSyntax, failurePolicy: failurePolicy, languageCode: languageCode)
            sourcePositions = appliesSourcePositionAttributes
        }
    }

    /// Where in a Markdown text something was: lines and UTF-8 columns, from 1, and the last one is part of it.
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public struct MarkdownSourcePosition: Hashable, Codable, Sendable {
        struct Offsets: Hashable, Codable, Sendable {
            var utf8: Int, utf16: Int, utf8NextCodePoint: Int, utf16CurrentCodePointLength: Int
        }
        public var startLine: Int { didSet { startOffsets = nil } }
        public var startColumn: Int { didSet { startOffsets = nil } }
        public var endLine: Int { didSet { endOffsets = nil } }
        public var endColumn: Int { didSet { endOffsets = nil } }
        var startOffsets: Offsets?
        var endOffsets: Offsets?

        public init(startLine: Int, startColumn: Int, endLine: Int, endColumn: Int) {
            self.startLine = startLine; self.startColumn = startColumn; self.endLine = endLine; self.endColumn = endColumn
        }
        public static func == (a: Self, b: Self) -> Bool {
            a.startLine == b.startLine && a.startColumn == b.startColumn && a.endLine == b.endLine && a.endColumn == b.endColumn
        }
        public func hash(into h: inout Hasher) { h.combine(startLine); h.combine(startColumn); h.combine(endLine); h.combine(endColumn) }

        func calculateOffsets<S: StringProtocol>(within text: S) -> (start: Offsets, end: Offsets)? {
            var line = 1, column = 1, utf8 = 0, utf16 = 0, start: Offsets?, end: Offsets?
            for c in text.unicodeScalars {
                let n8 = UTF8.width(c), n16 = UTF16.width(c)
                func here(_ l: Int, _ k: Int) -> Offsets? {
                    l == line && k >= column && k < column + n8
                        ? Offsets(utf8: utf8 + k - column, utf16: utf16, utf8NextCodePoint: utf8 + n8, utf16CurrentCodePointLength: n16) : nil
                }
                start = start ?? here(startLine, startColumn)
                end = end ?? here(endLine, endColumn)
                if let start, let end { return (start, end) }
                utf8 += n8; utf16 += n16; column += n8
                if c == "\n" { line += 1; column = 1 }
            }
            return nil
        }
    }
}

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension InlinePresentationIntent: Hashable, Codable, @unchecked Sendable {}

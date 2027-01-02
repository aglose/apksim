// AttributedString(markdown:), written from the CommonMark specification 0.31, that of GitHub's tables, strikethrough
// and links without brackets, and Apple's documentation of the attributes and of ^[text](attribute: value).
// Not done: source positions of `.full`, and HTML's entities but the common ones.

private struct Piece {
    var text: String
    var intent: InlinePresentationIntent = []
    var attributes = AttributeContainer()
    var from = 0, to = 0  // in the characters of the source
}

private typealias Keys = [String: any MarkdownDecodableAttributedStringKey.Type]

/// The object in ^[text]({...}), an attribute at a time.
private struct ExtendedAttributes: Decodable {
    struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    static let keys = CodingUserInfoKey(rawValue: "keys")!
    var container = AttributeContainer()

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Name.self)
        let keys = decoder.userInfo[Self.keys] as! Keys
        for name in c.allKeys {
            guard let key = keys[name.stringValue] else { continue }
            try add(key, c.superDecoder(forKey: name))
        }
    }
    private mutating func add<K: MarkdownDecodableAttributedStringKey>(_ key: K.Type, _ decoder: any Decoder) throws {
        container[K.self] = try K.decodeMarkdown(from: decoder)
    }
}

private struct Parser {
    let options: AttributedString.MarkdownParsingOptions
    let baseURL: URL?
    let keys: Keys
    var definitions: [String: (url: String, title: String?)] = [:]
    var out = AttributedString()
    var identity = 0
    var preserving: Bool { options.interpretedSyntax == .inlineOnlyPreservingWhitespace }

    // ---- Within a paragraph ----

    private struct Delimiter {
        let piece: Int, mark: Character
        var count: Int
        let original: Int, opens: Bool, closes: Bool
    }
    private struct Bracket {
        enum Kind { case link, image, attributes }
        let piece: Int, kind: Kind, delimiters: Int, start: Int  // start: where the mark itself is
        var active = true
    }

    func inline(_ text: String) throws -> [Piece] {
        let s = Array(text)
        var pieces: [Piece] = [], delimiters: [Delimiter] = [], brackets: [Bracket] = []
        var i = 0, plain = "", plainStart = 0
        var noEnd: [String: Int] = [:], left = 1 << 20

        func flush() {
            if !plain.isEmpty { pieces.append(Piece(text: plain, from: plainStart, to: i)) }
            plain = ""
        }
        func literal(_ t: String, _ n: Int) {
            if plain.isEmpty { plainStart = i }
            plain += t
            i += n
        }
        func add(_ t: String, _ n: Int, _ intent: InlinePresentationIntent = [], _ change: (inout AttributeContainer) -> Void = { _ in }) {
            flush()
            var p = Piece(text: t, intent: intent, from: i, to: i + n)
            change(&p.attributes)
            pieces.append(p)
            i += n
        }

        while i < s.count {
            let c = s[i]
            switch c {
            case "\\":
                guard i + 1 < s.count else { literal("\\", 1); continue }
                if s[i + 1].isNewline { add("\n", 2, .lineBreak) } else if s[i + 1].isPunctuationOfMarkdown {
                    literal(String(s[i + 1]), 2)
                } else {
                    literal("\\", 1)
                }
            case "`":
                let n = run(s, i)
                var j = i + n
                while j < s.count, !(s[j] == "`" && run(s, j) == n) { j += s[j] == "`" ? run(s, j) : 1 }
                guard j < s.count else { literal(String(repeating: "`", count: n), n); continue }
                var code = String(s[i + n ..< j].map { $0.isNewline ? " " : $0 })
                if code.count > 1, code.first == " ", code.last == " ", code.contains(where: { $0 != " " }) { code = String(code.dropFirst().dropLast()) }
                add(code, j + n - i, .code)
            case "*", "_", "~":
                let n = run(s, i)
                let before = i == 0 ? " " : s[i - 1], after = i + n < s.count ? s[i + n] : " "
                let left = !after.isWhitespace && (!after.isPunctuation && !after.isSymbol || before.isWhitespace || before.isPunctuation || before.isSymbol)
                let right = !before.isWhitespace && (!before.isPunctuation && !before.isSymbol || after.isWhitespace || after.isPunctuation || after.isSymbol)
                if c == "~" && n > 2 { literal(String(repeating: "~", count: n), n); continue }
                add(String(repeating: c, count: n), n)
                delimiters.append(Delimiter(piece: pieces.count - 1, mark: c, count: n, original: n,
                                            opens: c == "_" ? left && (!right || before.isPunctuation) : left,
                                            closes: c == "_" ? right && (!left || after.isPunctuation) : right))
            case "!" where i + 1 < s.count && s[i + 1] == "[":
                add("![", 2)
                brackets.append(Bracket(piece: pieces.count - 1, kind: .image, delimiters: delimiters.count, start: i - 2))
            case "^" where options.allowsExtendedAttributes && i + 1 < s.count && s[i + 1] == "[":
                add("^[", 2)
                brackets.append(Bracket(piece: pieces.count - 1, kind: .attributes, delimiters: delimiters.count, start: i - 2))
            case "[":
                add("[", 1)
                brackets.append(Bracket(piece: pieces.count - 1, kind: .link, delimiters: delimiters.count, start: i - 1))
            case "]":
                flush()
                guard let b = brackets.popLast(), b.active else { literal("]", 1); continue }
                if b.kind == .attributes {
                    guard let (body, end) = parenthesised(s, i + 1, &left) else { literal("]", 1); continue }
                    let decoder = JSONDecoder()
                    decoder.allowsJSON5 = true
                    decoder.userInfo[ExtendedAttributes.keys] = keys
                    let attributes: AttributeContainer
                    do { attributes = try decoder.decode(ExtendedAttributes.self, from: Data("{\(body)}".utf8)).container } catch {
                        if options.failurePolicy == .throwError { throw error }
                        literal("]", 1)
                        continue
                    }
                    Self.emphasise(&pieces, &delimiters, b.delimiters)
                    pieces[b.piece].text = ""
                    for p in b.piece ..< pieces.count { pieces[p].attributes.merge(attributes, mergePolicy: .keepCurrent) }
                    i = end
                    continue
                }
                guard let (target, title, end) = destination(s, i, b) else { literal("]", 1); continue }
                Self.emphasise(&pieces, &delimiters, b.delimiters)
                pieces[b.piece].text = ""
                let url = URL(string: target, relativeTo: baseURL)
                if b.kind == .image {
                    let alternative = pieces[b.piece...].map(\.text).joined()
                    pieces.removeSubrange(b.piece...)
                    var p = Piece(text: alternative.isEmpty ? "\u{FFFC}" : alternative, from: b.start, to: end)
                    p.attributes.imageURL = url
                    p.attributes.alternateDescription = title
                    pieces.append(p)
                } else {
                    for p in b.piece ..< pieces.count { pieces[p].attributes.link = url }
                    // No link within a link.
                    for k in brackets.indices where brackets[k].kind == .link { brackets[k].active = false }
                }
                i = end
            case "<":
                if let end = s[(i + 1)...].firstIndex(where: { $0 == ">" || $0 == "<" || $0.isWhitespace }), s[end] == ">", case let inside = String(s[i + 1 ..< end]),
                   inside.wholeMatch(of: /[A-Za-z][A-Za-z0-9+.\-]{1,31}:.*/) != nil || inside.wholeMatch(of: /[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*/) != nil {
                    add(inside, end + 1 - i) { $0.link = URL(string: inside.contains(":") ? inside : "mailto:" + inside) }
                } else if let end = tagEnd(s, i, &noEnd), let tag = String(s[i ... end]).wholeMatch(of: /<(?:\/?[A-Za-z][A-Za-z0-9\-]*(?:\s+[A-Za-z_:][\w.:\-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*\/?|!--.*?--|\?.*?\?|![A-Z].*?)>/) {
                    add(String(tag.output), tag.output.count, .inlineHTML)
                } else {
                    literal("<", 1)
                }
            case "&":
                if let m = String(s[i ..< Swift.min(s.count, i + 34)]).prefixMatch(of: /&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([A-Za-z][A-Za-z0-9]*));/) {
                    let scalar = m.output.1.flatMap { UInt32($0) } ?? m.output.2.flatMap { UInt32($0, radix: 16) }
                    let text = scalar.map { String(Character(UnicodeScalar($0 == 0 ? 0xFFFD : $0) ?? "\u{FFFD}")) } ?? m.output.3.flatMap { entities[String($0)] }
                    literal(text ?? "&", text == nil ? 1 : m.output.0.count)
                } else {
                    literal("&", 1)
                }
            case _ where c.isNewline && !preserving:
                var spaces = 0
                while plain.last == " " { plain.removeLast(); spaces += 1 }
                if plain.isEmpty { while let last = pieces.indices.last, pieces[last].intent.isEmpty, pieces[last].text.last == " " { pieces[last].text.removeLast(); spaces += 1 } }
                var n = 1
                while i + n < s.count, s[i + n].isWhitespace { n += 1 }
                if i + n == s.count && options.interpretedSyntax == .full { i += n } else if spaces >= 2 { add("\n", n, .lineBreak) } else { add(" ", n, .softBreak) }
            case "h", "w":
                if i == 0 || s[i - 1].isWhitespace || "*_~(".contains(s[i - 1]), let link = bare(s, i) {
                    let address = String(s[i ..< i + link])
                    add(address, link) { $0.link = URL(string: c == "w" ? "http://" + address : address) }
                } else {
                    literal(String(c), 1)
                }
            default:
                literal(String(c), 1)
            }
        }
        flush()
        Self.emphasise(&pieces, &delimiters, 0)
        // Marks that opened nothing are text like that around them, and one piece with it: each costs an attributed string.
        var out: [Piece] = []
        for p in pieces where !p.text.isEmpty {
            if let last = out.last, last.to == p.from, last.intent == p.intent, last.attributes == AttributeContainer(), p.attributes == AttributeContainer() {
                out[out.count - 1].text += p.text
                out[out.count - 1].to = p.to
            } else {
                out.append(p)
            }
        }
        return out
    }

    private func run(_ s: [Character], _ i: Int) -> Int { s[i...].prefix { $0 == s[i] }.count }

    /// How long the address is that begins here without brackets.
    private func bare(_ s: [Character], _ i: Int) -> Int? {
        let rest = String(s[i ..< Swift.min(s.count, i + 8)])
        guard let scheme = ["https://", "http://", "www."].first(where: rest.hasPrefix) else { return nil }
        let host = i + (scheme == "www." ? 0 : scheme.count)
        guard let dot = s[host...].firstIndex(where: { $0 == "." || $0 == "/" || $0 == "<" || $0.isWhitespace }), s[dot] == "." else { return nil }
        let text = s[i...].prefix { !$0.isWhitespace && $0 != "<" }
        var n = text.count, open = 0  // more ")" than "("
        for c in text { if c == ")" { open += 1 } else if c == "(" { open -= 1 } }
        while n > 0 {
            let last = s[i + n - 1]
            if last == ")" && open > 0 { open -= 1 } else if !"?!.,:*_~'\";".contains(last) { break }
            n -= 1
        }
        return dot < i + n && n > 4 ? n : nil
    }

    /// The text between parentheses, whose quotes may have some.
    /// `left`: how much may be looked at in vain, in all. UNDOCUMENTED
    private func parenthesised(_ s: [Character], _ i: Int, _ left: inout Int) -> (String, Int)? {
        guard left > 0, i < s.count, s[i] == "(" else { return nil }
        var depth = 0, quote: Character?, j = i
        while j < s.count {
            let c = s[j]
            if let q = quote { if c == "\\" { j += 1 } else if c == q { quote = nil } }
            else if c == "'" || c == "\"" { quote = c }
            else if c == "(" { depth += 1; if depth > 32 { break } }
            else if c == ")" { depth -= 1; if depth == 0 { return (String(s[i + 1 ..< j]), j + 1) } }
            j += 1
        }
        left -= j - i
        return nil
    }

    /// Where the link whose text ends at i goes: "(url 'title')", or the name of a definition.
    private func destination(_ s: [Character], _ i: Int, _ b: Bracket) -> (String, String?, Int)? {
        if i + 1 < s.count, s[i + 1] == "(", let found = Self.address(s, i + 2) { return found }
        if definitions.isEmpty { return nil }
        // A label has at most 999 characters: the text of the outermost of many brackets is not looked at again for each.
        func defined(_ from: Int, _ to: Int, _ end: Int) -> (String, String?, Int)? {
            to - from > 999 ? nil : definitions[Self.label(String(s[from ..< to]))].map { ($0.url, $0.title, end) }
        }
        let own = b.start + (b.kind == .image ? 2 : 1)
        if i + 1 < s.count, s[i + 1] == "[", let close = s[(i + 2)...].prefix(1000).firstIndex(of: "]") {
            return close > i + 2 ? defined(i + 2, close, close + 1) : defined(own, i, close + 1)
        }
        return defined(own, i, i + 1)
    }
    /// Where the tag, comment or instruction that may begin at `i` ends: only so much is looked at closely. `noEnd`: up to where there is no
    /// end of a kind, so that many that begin do not each look for it.
    private func tagEnd(_ s: [Character], _ i: Int, _ noEnd: inout [String: Int]) -> Int? {
        guard i + 2 < s.count else { return nil }
        if s[i + 1] == "!" || s[i + 1] == "?" {
            let comment = s[i + 1] == "!" && s[i + 2] == "-"
            let close: [Character] = comment ? ["-", "-", ">"] : s[i + 1] == "?" ? ["?", ">"] : [">"]
            if i < noEnd[String(close)] ?? 0 { return nil }
            var j = i + (comment ? 4 : 2)
            while j + close.count <= s.count, !s[j].isNewline {
                if s[j] == close[0], s[j ..< j + close.count].elementsEqual(close) { return j + close.count - 1 }
                j += 1
            }
            noEnd[String(close)] = j
            return nil
        }
        guard s[i + 1] == "/" || s[i + 1].isLetter else { return nil }
        var j = i + 1, quote: Character?
        while j < s.count {
            if let q = quote { if s[j] == q { quote = nil } } else if s[j] == ">" { return j } else if s[j] == "<" { return nil } else if s[j] == "\"" || s[j] == "'" { quote = s[j] }
            j += 1
        }
        return nil
    }
    /// What is in the parentheses of a link: where to, its title, and the place after them. Neither an address in angle brackets nor
    /// a title in parentheses has another one of its opening mark in it, so many that begin and do not end cost no more than their length.
    private static func address(_ s: [Character], _ from: Int) -> (String, String?, Int)? {
        var j = from
        func spaces() { while j < s.count, s[j].isWhitespace { j += 1 } }
        func until(_ close: Character, not open: Character?, lines: Bool) -> String? {
            var text = ""
            while j < s.count, s[j] != close {
                if s[j] == open || !lines && s[j].isNewline { return nil }
                if s[j] == "\\", j + 1 < s.count, s[j + 1].isPunctuationOfMarkdown { j += 1 }
                text.append(s[j])
                j += 1
            }
            j += 1
            return j <= s.count ? text : nil
        }
        spaces()
        var target = ""
        if j < s.count, s[j] == "<" {
            j += 1
            guard let inside = until(">", not: "<", lines: false) else { return nil }
            target = inside
        } else {
            var depth = 0
            while j < s.count, !s[j].isWhitespace {
                if s[j] == "\\", j + 1 < s.count, s[j + 1].isPunctuationOfMarkdown { j += 1 } else if s[j] == "(" { depth += 1 } else if s[j] == ")" { if depth == 0 { break }; depth -= 1 }
                if depth > 32 { return nil }  // the least that the specification asks for; without an end "[a](" many times takes for ever
                target.append(s[j])
                j += 1
            }
        }
        spaces()
        var title: String?
        if j < s.count, let close = ["\"": "\"", "'": "'", "(": ")"][s[j]].map(Character.init) {
            let open = s[j]
            j += 1
            title = until(close, not: open == "(" ? open : nil, lines: true)
            if title == nil { return nil }
            spaces()
        }
        return j < s.count && s[j] == ")" ? (target, title, j + 1) : nil
    }
    static func label(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }

    /// The specification's "process emphasis": finds the opening mark of each closing one.
    private static func emphasise(_ pieces: inout [Piece], _ all: inout [Delimiter], _ bottom: Int) {
        // For each sort of closing mark, where the marks begin that may open it: those before were looked at for another one of the sort.
        struct Sort: Hashable { let mark: Character, opens: Bool, rest: Int }
        var lowest: [Sort: Int] = [:]
        var c = bottom
        while c < all.count {
            guard all[c].closes else { c += 1; continue }
            let sort = Sort(mark: all[c].mark, opens: all[c].opens, rest: all[c].mark == "~" ? all[c].count : all[c].original % 3)
            let first = lowest[sort] ?? bottom
            var o = c - 1
            while o >= first {
                let a = all[o], b = all[c]
                let odd = a.mark != "~" && (a.closes || b.opens) && (a.original + b.original) % 3 == 0 && !(a.original % 3 == 0 && b.original % 3 == 0)
                if a.mark == b.mark && a.opens && !odd && (a.mark != "~" || a.count == b.count) { break }
                o -= 1
            }
            guard o >= first else {
                lowest[sort] = c
                if all[c].opens { c += 1 } else { all.remove(at: c) }
                continue
            }
            let mark = all[c].mark, use = mark == "~" ? all[c].count : all[o].count >= 2 && all[c].count >= 2 ? 2 : 1
            let intent: InlinePresentationIntent = mark == "~" ? .strikethrough : use == 2 ? .stronglyEmphasized : .emphasized
            for p in all[o].piece + 1 ..< all[c].piece { pieces[p].intent.insert(intent) }
            pieces[all[o].piece].text.removeLast(use)
            pieces[all[c].piece].text.removeLast(use)
            all.removeSubrange(o + 1 ..< c)
            c = o + 1
            lowest = lowest.mapValues { Swift.min($0, c) }
            all[o].count -= use
            all[c].count -= use
            if all[c].count == 0 { all.remove(at: c) }
            if all[o].count == 0 { all.remove(at: o); c -= 1; lowest = lowest.mapValues { $0 > o ? $0 - 1 : $0 } }
        }
        all.removeSubrange(bottom...)
    }

    // ---- Paragraphs and what holds them ----

    private mutating func emit(_ pieces: [Piece], _ block: PresentationIntent?, _ change: (inout AttributeContainer) -> Void = { _ in }) {
        for p in pieces {
            var a = p.attributes
            if !p.intent.isEmpty { a.inlinePresentationIntent = p.intent }
            a.presentationIntent = block
            a.languageIdentifier = options.languageCode
            change(&a)
            out += AttributedString(p.text, attributes: a)
        }
    }
    private mutating func block(_ kind: PresentationIntent.Kind, _ parent: PresentationIntent?) -> PresentationIntent {
        identity += 1
        return PresentationIntent(kind, identity: identity, parent: parent)
    }

    mutating func inlineOnly(_ text: String) throws {
        let pieces = try inline(text)
        guard options.appliesSourcePositionAttributes else { return emit(pieces, nil) }
        var starts = [0]
        for (i, c) in text.enumerated() where c.isNewline { starts.append(i + 1) }
        func place(_ i: Int) -> (Int, Int) { let line = starts.lastIndex { $0 <= i }!; return (line + 1, i - starts[line] + 1) }
        for p in pieces {
            let (a, b) = (place(p.from), place(Swift.max(p.from, p.to - 1)))
            emit([p], nil) { $0.markdownSourcePosition = .init(startLine: a.0, startColumn: a.1, endLine: b.0, endColumn: b.1) }
        }
    }

    mutating func full(_ text: String) throws {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.contains("\t") ? Self.untabbed($0) : String($0) }
        // Definitions may stand after their use.
        var fenced = false
        lines = lines.filter { line in
            if line.prefixMatch(of: /\ {0,3}(```|~~~)/) != nil { fenced.toggle() }
            guard !fenced, let m = line.wholeMatch(of: /\ {0,3}\[([^\]^][^\]]*)\]: *(<[^>]*>|[^<\s]\S*)(?: +(?:"(.*)"|'(.*)'|\((.*)\)))? */) else { return true }
            let label = Self.label(String(m.output.1)), url = m.output.2.hasPrefix("<") ? String(m.output.2.dropFirst().dropLast()) : String(m.output.2)
            if definitions[label] == nil { definitions[label] = (url, (m.output.3 ?? m.output.4 ?? m.output.5).map { String($0) }) }
            return false
        }
        try blocks(lines, nil)
    }
    private static func untabbed(_ s: Substring) -> String {
        var out = ""
        var leading = true
        for c in s {
            if c == "\t" && leading { out += String(repeating: " ", count: 4 - out.count % 4) } else { out.append(c); leading = leading && " >-*+".contains(c) }
        }
        return out
    }

    private static func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }
    private static func blank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }
    private static func heading(_ s: String) -> (Int, String)? {
        guard let m = s.wholeMatch(of: /\ {0,3}(#{1,6})(?: +(.*?))?(?: +#+)? */) else { return nil }
        return (m.output.1.count, m.output.2.map { $0.allSatisfy { $0 == "#" } ? "" : String($0) } ?? "")
    }
    private static func thematic(_ s: String) -> Bool { s.wholeMatch(of: /\ {0,3}(?:(?:- *){3,}|(?:\* *){3,}|(?:_ *){3,})/) != nil }
    private static func fence(_ s: String) -> (Character, Int, Int, String)? {
        guard let m = s.wholeMatch(of: /( {0,3})(`{3,}|~{3,}) *(.*?) */), !(m.output.2.first == "`" && m.output.3.contains("`")) else { return nil }
        return (m.output.2.first!, m.output.2.count, m.output.1.count, String(m.output.3))
    }
    private static func item(_ s: String) -> (mark: Character, ordinal: Int?, content: Int, empty: Bool)? {
        guard !thematic(s), let m = s.prefixMatch(of: /( {0,3})(?:([\-+*])|(\d{1,9})([.)]))( +|$)/) else { return nil }
        let marker = m.output.0.count - m.output.5.count, empty = m.output.0.count == s.count
        let gap = empty || m.output.5.count > 4 ? 1 : m.output.5.count
        return (m.output.2?.first ?? m.output.4!.first!, m.output.3.flatMap { Int($0) }, marker + gap, empty)
    }
    private static func html(_ s: String) -> Bool { s.prefixMatch(of: /\ {0,3}<(?:\/?[A-Za-z][A-Za-z0-9\-]*(?:[\s\/>]|$)|!--|\?|![A-Z])/) != nil }
    private static func row(_ s: String) -> [String] {
        var cells = [""], escaped = false
        for c in s.trimmingCharacters(in: .whitespaces) {
            if c == "|" && !escaped { cells.append("") } else { if c == "|" { cells[cells.count - 1].removeLast() }; cells[cells.count - 1].append(c) }
            escaped = c == "\\" && !escaped
        }
        if cells.first == "" { cells.removeFirst() }
        if let last = cells.last, blank(last) { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    /// Whether a line ends the paragraph before it.
    private static func interrupts(_ s: String) -> Bool {
        if indent(s) >= 4 { return false }
        if let i = item(s) { return !i.empty && (i.ordinal ?? 1) == 1 }
        return heading(s) != nil || thematic(s) || fence(s) != nil || s.prefixMatch(of: /\ {0,3}>/) != nil
    }

    private mutating func blocks(_ lines: [String], _ parent: PresentationIntent?) throws {
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if Self.blank(line) { i += 1; continue }
            if Self.indent(line) >= 4 {
                var code: [String] = []
                while i < lines.count, Self.blank(lines[i]) || Self.indent(lines[i]) >= 4 { code.append(String(lines[i].dropFirst(4))); i += 1 }
                while let last = code.last, Self.blank(last) { code.removeLast() }
                emit([Piece(text: code.joined(separator: "\n") + "\n")], block(.codeBlock(languageHint: nil), parent))
            } else if let (mark, count, indent, info) = Self.fence(line) {
                var code = ""
                i += 1
                while i < lines.count {
                    if let end = Self.fence(lines[i]), end.0 == mark, end.1 >= count, end.3.isEmpty { break }
                    code += lines[i].dropFirst(Swift.min(indent, Self.indent(lines[i]))) + "\n"
                    i += 1
                }
                i += 1
                emit([Piece(text: code)], block(.codeBlock(languageHint: info.split(separator: " ").first.map { String($0) }), parent))
            } else if let (level, text) = Self.heading(line) {
                let intent = block(.header(level: level), parent)
                emit(try inline(text), intent)
                i += 1
            } else if Self.thematic(line) {
                emit([Piece(text: "\u{2E3B}")], block(.thematicBreak, parent))
                i += 1
            } else if line.prefixMatch(of: /\ {0,3}>/) != nil {
                var inner: [String] = [], open = false
                while i < lines.count {
                    if let m = lines[i].prefixMatch(of: /\ {0,3}> ?/) { inner.append(String(lines[i][m.range.upperBound...])) }
                    else if open, !Self.blank(lines[i]), !Self.interrupts(lines[i]) { inner.append(lines[i]) }
                    else { break }
                    open = !Self.blank(inner.last!) && Self.fence(inner.last!) == nil
                    i += 1
                }
                try blocks(inner, block(.blockQuote, parent))
            } else if let first = Self.item(line) {
                let list = block(first.ordinal == nil ? .unorderedList : .orderedList, parent)
                var ordinal = first.ordinal ?? 1
                while i < lines.count, let it = Self.item(lines[i]), it.mark == first.mark {
                    var inner = [String(lines[i].dropFirst(it.content))], blank = false
                    i += 1
                    while i < lines.count {
                        if Self.blank(lines[i]) { if it.empty && inner.count == 1 { break }; inner.append(""); blank = true }
                        else if Self.indent(lines[i]) >= it.content { inner.append(String(lines[i].dropFirst(it.content))); blank = false }
                        else if !blank, !Self.interrupts(lines[i]), Self.item(lines[i]) == nil { inner.append(lines[i]) }
                        else { break }
                        i += 1
                    }
                    let intent = block(.listItem(ordinal: ordinal), list), before = out.endIndex, empty = out.runs.isEmpty
                    try blocks(inner, intent)
                    let start = empty ? out.startIndex : before
                    if start < out.endIndex { out[start...].listItemDelimiter = first.mark }
                    ordinal += 1
                    while i < lines.count, Self.blank(lines[i]) { i += 1 }
                }
            } else if Self.html(line) {
                let start = i
                while i < lines.count, !Self.blank(lines[i]) { i += 1 }
                emit([Piece(text: lines[start ..< i].joined(separator: "\n") + "\n", intent: .blockHTML)], parent)
            } else if i + 1 < lines.count, line.contains("|"), lines[i + 1].contains("-"), case let marks = Self.row(lines[i + 1]), case let head = Self.row(line), marks.count == head.count,
                      marks.allSatisfy({ $0.wholeMatch(of: /:?-+:?/) != nil }) {
                let columns = marks.map { PresentationIntent.TableColumn(alignment: $0.hasSuffix(":") ? $0.hasPrefix(":") ? .center : .right : .left) }
                let table = block(.table(columns: columns), parent)
                func cells(_ texts: [String], _ row: PresentationIntent) throws {
                    for (c, text) in texts.prefix(columns.count).enumerated() { let cell = block(.tableCell(columnIndex: c), row); emit(try inline(text), cell) }
                }
                try cells(head, block(.tableHeaderRow, table))
                i += 2
                var row = 1
                while i < lines.count, !Self.blank(lines[i]), !Self.interrupts(lines[i]) {
                    try cells(Self.row(lines[i]), block(.tableRow(rowIndex: row), table))
                    row += 1
                    i += 1
                }
            } else {
                var text = [String(line.drop { $0 == " " })], level = 0
                i += 1
                while i < lines.count, !Self.blank(lines[i]) {
                    if let m = lines[i].wholeMatch(of: /\ {0,3}(=+|-+) */) { level = m.output.1.first == "=" ? 1 : 2; i += 1; break }
                    if Self.interrupts(lines[i]) { break }
                    text.append(String(lines[i].drop { $0 == " " }))
                    i += 1
                }
                let intent = block(level == 0 ? .paragraph : .header(level: level), parent)
                emit(try inline(text.joined(separator: "\n")), intent)
            }
        }
    }
}

extension Character {
    /// ASCII punctuation, which a backslash takes the meaning from.
    fileprivate var isPunctuationOfMarkdown: Bool { asciiValue.map { (0x21 ... 0x2F).contains($0) || (0x3A ... 0x40).contains($0) || (0x5B ... 0x60).contains($0) || (0x7B ... 0x7E).contains($0) } ?? false }
}

private let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "\u{A9}", "reg": "\u{AE}", "trade": "\u{2122}", "hellip": "\u{2026}", "mdash": "\u{2014}", "ndash": "\u{2013}",
                        "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}", "laquo": "\u{AB}", "raquo": "\u{BB}", "bull": "\u{2022}", "middot": "\u{B7}", "deg": "\u{B0}", "euro": "\u{20AC}", "pound": "\u{A3}",
                        "yen": "\u{A5}", "cent": "\u{A2}", "sect": "\u{A7}", "para": "\u{B6}", "times": "\u{D7}", "divide": "\u{F7}", "plusmn": "\u{B1}", "larr": "\u{2190}", "uarr": "\u{2191}", "rarr": "\u{2192}", "darr": "\u{2193}"]

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension AttributedString {
    private init(_ text: String, _ options: MarkdownParsingOptions, _ baseURL: URL?, _ keys: Keys) throws {
        var parser = Parser(options: options, baseURL: baseURL, keys: keys)
        if options.interpretedSyntax == .full { try parser.full(text) } else { try parser.inlineOnly(text) }
        self = parser.out
    }
    private static func text(_ data: Data) throws -> String {
        guard let s = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return s
    }

    public init(markdown: String, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown, options, baseURL, AttributeScopes.FoundationAttributes.markdownKeyTypes())
    }
    public init(markdown: Data, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Self.text(markdown), options: options, baseURL: baseURL)
    }
    public init(contentsOf url: URL, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Data(contentsOf: url), options: options, baseURL: baseURL)
    }
    public init<S: AttributeScope>(markdown: String, including scope: S.Type, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown, options, baseURL, S.markdownKeyTypes())
    }
    public init<S: AttributeScope>(markdown: String, including scope: KeyPath<AttributeScopes, S.Type>, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: markdown, including: S.self, options: options, baseURL: baseURL)
    }
    public init<S: AttributeScope>(markdown: Data, including scope: S.Type, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Self.text(markdown), including: S.self, options: options, baseURL: baseURL)
    }
    public init<S: AttributeScope>(markdown: Data, including scope: KeyPath<AttributeScopes, S.Type>, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Self.text(markdown), including: S.self, options: options, baseURL: baseURL)
    }
    public init<S: AttributeScope>(contentsOf url: URL, including scope: S.Type, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Data(contentsOf: url), including: S.self, options: options, baseURL: baseURL)
    }
    public init<S: AttributeScope>(contentsOf url: URL, including scope: KeyPath<AttributeScopes, S.Type>, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: Data(contentsOf: url), including: S.self, options: options, baseURL: baseURL)
    }
}

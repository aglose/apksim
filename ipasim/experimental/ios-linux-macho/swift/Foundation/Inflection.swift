// Agreement in number of the English phrases that an app marks with `^[\(count) item](inflect: true)`: "2 items". Other languages, gender and
// terms of address are Apple's grammar engine's, and a phrase that asks for them stays as the table has it, with a gap.
@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

@available(macOS 12, iOS 15, tvOS 15, watchOS 8, *)
extension AttributedString {
    func agreed(_ language: String) -> AttributedString {
        var out = self
        // From the end, so that the places before stay.
        for (rule, range) in runs[\.inflect].reversed() {
            guard let rule else { continue }
            var many: Bool?
            if case .explicit(let m) = rule {
                if let n = m.number { many = n != .singular } else if m.grammaticalGender != nil || m.partOfSpeech != nil { gap("agreement in anything but number"); continue }
            }
            let phrase = String(characters[range])
            if many == nil {
                guard let n = phrase.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "," }).first(where: { $0.contains(where: \.isNumber) }) else { continue }
                many = n != "1"
            }
            if language != "en" { gap("agreement in number in another language than English"); continue }
            guard many!, let word = phrase.lastIndex(where: \.isLetter) else { continue }
            let start = phrase[...word].lastIndex(where: { !$0.isLetter && $0 != "'" && $0 != "\u{2019}" }).map(phrase.index(after:)) ?? phrase.startIndex
            let one = String(phrase[start ... word]), all = AttributedString.plural(one)
            if all == one { continue }
            let from = characters.index(range.lowerBound, offsetBy: phrase.distance(from: phrase.startIndex, to: start)), to = characters.index(from, offsetBy: one.count)
            var new = AttributedString(all)
            new.setAttributes(self[from ..< to].runs.first?.attributes ?? AttributeContainer())
            out.replaceSubrange(out.index(like: from, of: self) ..< out.index(like: to, of: self), with: new)
        }
        return out
    }
    private func index(like i: Index, of o: AttributedString) -> Index { characters.index(startIndex, offsetBy: o.characters.distance(from: o.startIndex, to: i)) }

    private static let irregular = ["person": "people", "child": "children", "man": "men", "woman": "women", "foot": "feet", "tooth": "teeth", "goose": "geese", "mouse": "mice", "is": "are", "was": "were",
        "has": "have", "this": "these", "that": "those", "leaf": "leaves", "life": "lives", "knife": "knives", "wife": "wives", "half": "halves", "shelf": "shelves", "loaf": "loaves", "wolf": "wolves",
        "hero": "heroes", "potato": "potatoes", "tomato": "tomatoes", "echo": "echoes", "quiz": "quizzes", "index": "indices", "analysis": "analyses", "crisis": "crises", "criterion": "criteria"]
    private static let same: Set = ["sheep", "fish", "series", "species", "aircraft", "deer", "people", "children", "men", "women", "feet", "teeth", "are", "were", "have", "data", "media", "min", "sec", "hr", "km", "cm", "mm", "kg", "mi", "GB", "MB", "KB", "news", "information"]
    /// A word that seems to be a plural already stays: "2 items".
    static func plural(_ w: String) -> String {
        let l = w.lowercased()
        if same.contains(w) || same.contains(l) { return w }
        if let p = irregular[l] { return w == l ? p : w == w.uppercased() ? p.uppercased() : p.prefix(1).uppercased() + p.dropFirst() }
        if l.count < 2 { return w }
        let s = w == w.uppercased() && w.count > 3
        func with(_ end: String) -> String { w + (s ? end.uppercased() : end) }
        if ["ss", "sh", "ch", "x", "z", "us"].contains(where: l.hasSuffix) { return with("es") }
        if l.hasSuffix("s") { return w }
        if l.hasSuffix("y"), !"aeiou".contains(l.dropLast().last!) { return String(w.dropLast()) + (s ? "IES" : "ies") }
        return with("s")
    }
}

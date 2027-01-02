// The results of a query in sections (iOS 27), which _SwiftData_SwiftUI makes.
public struct ResultsSection<Element: PersistentModel, SectionTitle: Hashable>: Identifiable, Equatable, RandomAccessCollection {
    public let title: SectionTitle
    let models: [Element]
    public var id: SectionTitle { title }
    public var startIndex: Int { 0 }
    public var endIndex: Int { models.count }
    public subscript(position: Int) -> Element { models[position] }
    public static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.models == b.models }
}

public struct SectionedResults<Element: PersistentModel, SectionTitle: Hashable>: Equatable, RandomAccessCollection {
    let sections: [ResultsSection<Element, SectionTitle>], places: [SectionTitle: Int]
    /// UNDOCUMENTED: the sections come in the order of their first models.
    public init(_apx models: [Element], by title: (Element) -> SectionTitle) {
        var titles: [SectionTitle] = [], groups: [SectionTitle: [Element]] = [:]
        for m in models {
            let t = title(m)
            if groups[t] == nil { titles.append(t) }
            groups[t, default: []].append(m)
        }
        sections = titles.map { ResultsSection(title: $0, models: groups[$0]!) }
        places = Dictionary(uniqueKeysWithValues: titles.enumerated().map { ($1, $0) })
    }
    public var sectionTitles: [SectionTitle] { sections.map(\.title) }
    public func contains(sectionTitle title: SectionTitle) -> Bool { places[title] != nil }
    public func index(ofSectionTitled title: SectionTitle) -> Int? { places[title] }
    public subscript(sectionTitle title: SectionTitle) -> ResultsSection<Element, SectionTitle>? { places[title].map { sections[$0] } }
    public var startIndex: Int { 0 }
    public var endIndex: Int { sections.count }
    public subscript(position: Int) -> ResultsSection<Element, SectionTitle> { sections[position] }
    public static func == (a: Self, b: Self) -> Bool { a.sections == b.sections }
}

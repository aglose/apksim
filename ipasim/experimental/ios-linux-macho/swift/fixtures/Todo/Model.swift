import Foundation
import Observation

struct TodoItem: Identifiable, Hashable {
    let id: Int
    var title: String
    var isDone = false
    var priority = Priority.normal
    var minutes = 15
    var due: Date?

    enum Priority: String, CaseIterable, Identifiable, Comparable {
        case low, normal, high
        var id: Self { self }
        var title: LocalizedStringResource {
            switch self {
            case .low: "Low"
            case .normal: "Normal"
            case .high: "High"
            }
        }
        static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
    }
}

@Observable final class TodoStore {
    var items = [TodoItem(id: 1, title: "Buy milk"), TodoItem(id: 2, title: "Call Bo", priority: .high), TodoItem(id: 3, title: "Pack bags", minutes: 45)]
    var filter = Filter.all
    @ObservationIgnored private var nextID = 4

    enum Filter: String, CaseIterable { case all = "All", open = "Open", done = "Done" }

    var visible: [TodoItem] {
        switch filter {
        case .all: items
        case .open: items.filter { !$0.isDone }
        case .done: items.filter(\.isDone)
        }
    }
    var openMinutes: Int { items.lazy.filter { !$0.isDone }.map(\.minutes).reduce(0, +) }

    @discardableResult func add(_ title: String) throws -> TodoItem {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TodoError.empty }
        guard !items.contains(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) else { throw TodoError.twice(title) }
        defer { nextID += 1 }
        items.append(TodoItem(id: nextID, title: title))
        return items[items.count - 1]
    }

    func toggle(_ item: TodoItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].isDone.toggle()
    }
}

enum TodoError: LocalizedError {
    case empty, twice(String)
    var errorDescription: String? {
        switch self {
        case .empty: "A task needs a title."
        case .twice(let title): "“\(title)” is on the list already."
        }
    }
}

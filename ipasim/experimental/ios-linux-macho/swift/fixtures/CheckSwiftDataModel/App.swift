import Foundation
import SwiftData

// The same shape as Notebook without the views. Runs the compiler's real @Model accessors.
@Model
final class Note {
    var title: String
    var created: Date
    var isPinned = false
    @Relationship(deleteRule: .cascade, inverse: \Tag.note) var tags: [Tag] = []

    init(_ title: String) {
        self.title = title
        self.created = Date(timeIntervalSince1970: 123)
    }
}

@Model
final class Tag {
    @Attribute(.unique) var name: String
    var note: Note?
    init(_ name: String) { self.name = name }
}

@Model
final class Shelf {
    @Relationship(deleteRule: .cascade, inverse: \Book.shelf) var books: [Book]?
    init() {}
}

@Model
final class Book {
    var shelf: Shelf?
    var title: String
    init(_ title: String) { self.title = title }
}

@main
struct CheckSwiftDataModel {
    static func optionalCollection() throws {
        let store = try ModelContainer(for: Shelf.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let writer = ModelContext(store)
        let shelf = Shelf()
        precondition(shelf.books == nil)
        writer.insert(shelf)
        precondition(shelf.books == nil)
        try writer.save()
        precondition(shelf.books?.isEmpty == true)
        shelf.books = [Book("A"), Book("B")]
        try writer.save()
        let reader = ModelContext(store)
        let shelves = try reader.fetch(FetchDescriptor<Shelf>())
        let copy = shelves[0]
        let books = copy.books!
        precondition(books.count == 2 && books.allSatisfy { $0.shelf === copy })
        copy.books = nil
        precondition(copy.books?.isEmpty == true && books.allSatisfy { $0.shelf == nil })
        try reader.save()
        let reread = try ModelContext(store).fetch(FetchDescriptor<Shelf>())
        precondition(reread[0].books?.isEmpty == true)
    }

    static func main() throws {
        try optionalCollection()
        let memory = try ModelContainer(for: Note.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        // Discover Note in the opposite direction as well, through Tag's optional inverse.
        let byTag = try ModelContainer(for: Tag.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try seed(byTag)
        try check(byTag)
        try seed(memory)
        try check(memory)

        let disk = try ModelContainer(for: Note.self, Tag.self)
        let count = try ModelContext(disk).fetchCount(FetchDescriptor<Note>())
        if count == 0 {
            try seed(disk)
            print("Notebook saved")
        } else {
            try check(disk)
            print("Notebook reloaded")
        }
    }

    static func seed(_ container: ModelContainer) throws {
        let context = ModelContext(container)
        let pears = Note("Pears")
        let apples = Note("Apples")
        context.insert(pears)
        context.insert(apples)
        pears.tags.append(Tag("fruit"))
        pears.isPinned = true
        try context.save()
    }

    static func check(_ container: ModelContainer) throws {
        let reader = ModelContext(container)
        let notes = try reader.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\Note.title)]))
        precondition(notes.map(\.title) == ["Apples", "Pears"])
        let pinned = try reader.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.isPinned }))
        precondition(pinned.count == 1 && pinned.first === notes[1])
        let note = notes[1]
        precondition(note.created.timeIntervalSince1970 == 123)
        precondition(note.tags.map(\.name) == ["fruit"] && note.tags[0].note === note)
        reader.delete(note)
        try reader.save()
        let remaining = try reader.fetchCount(FetchDescriptor<Tag>())
        precondition(remaining == 0)
        print("SwiftData models passed")
    }
}

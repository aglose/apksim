import SwiftData
import SwiftUI

// SwiftData: models made by the @Model macro, a relationship, @Query with an order, and a predicate.
@Model
final class Note {
    var title: String
    var text: String
    var created: Date
    var isPinned = false
    @Relationship(deleteRule: .cascade, inverse: \Tag.note) var tags: [Tag] = []

    init(title: String, text: String = "", created: Date = .now) {
        self.title = title
        self.text = text
        self.created = created
    }
}

@Model
final class Tag {
    @Attribute(.unique) var name: String
    var note: Note?
    init(name: String) { self.name = name }
}

@main
struct NotebookApp: App {
    var body: some Scene {
        WindowGroup { NoteList() }
            .modelContainer(for: [Note.self, Tag.self])
    }
}

struct NoteList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Note.title)]) private var notes: [Note]
    @Query(filter: #Predicate<Note> { $0.isPinned }) private var pinned: [Note]
    @State private var title = ""

    var body: some View {
        NavigationStack {
            List {
                Section("New") {
                    TextField("Title", text: $title)
                    Button("Add Note", action: add).disabled(title.isEmpty)
                }
                Section("\(notes.count) notes, \(pinned.count) pinned") {
                    ForEach(notes) { note in
                        NavigationLink(note.title) { NoteEditor(note: note) }
                    }
                    .onDelete { offsets in for i in offsets { context.delete(notes[i]) } }
                }
            }
            .navigationTitle("Notebook")
        }
    }

    private func add() {
        let note = Note(title: title)
        context.insert(note)
        note.tags.append(Tag(name: "tag of \(title)"))
        title = ""
        try? context.save()
    }
}

struct NoteEditor: View {
    @Bindable var note: Note

    var body: some View {
        Form {
            TextField("Title", text: $note.title)
            Toggle("Pinned", isOn: $note.isPinned)
            Text(note.tags.map(\.name).joined(separator: ", "))
        }
        .navigationTitle("Note")
    }
}

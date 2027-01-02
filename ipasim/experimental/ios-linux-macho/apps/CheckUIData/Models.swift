import Observation
import SwiftData
import SwiftUI

// What `@Model final class Note { var title: String; var isPinned = false }` is in Xcode.
final class Note: PersistentModel {
  private let registrar = ObservationRegistrar()
  private var backing: any BackingData<Note>
  var persistentBackingData: any BackingData<Note> { get { backing } set { backing = newValue } }
  static var schemaMetadata: [Schema.PropertyMetadata] { [.init(name: "title", keypath: \Note.title), .init(name: "isPinned", keypath: \Note.isPinned, defaultValue: false)] }
  init(backingData: any BackingData<Note>) { backing = backingData }
  init(_ title: String) { backing = Note.createBackingData(); self.title = title }
  var title: String {
    get { registrar.access(self, keyPath: \.title); return getValue(forKey: \.title) }
    set { registrar.withMutation(of: self, keyPath: \.title) { setValue(forKey: \.title, to: newValue) } }
  }
  var isPinned: Bool {
    get { registrar.access(self, keyPath: \.isPinned); return getValue(forKey: \.isPinned) }
    set { registrar.withMutation(of: self, keyPath: \.isPinned) { setValue(forKey: \.isPinned, to: newValue) } }
  }
}

struct ModelsPage: View {
  @State private var part = ""
  @State private var local = false
  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 10) {
        Button("part '\(part)'") { part = part.isEmpty ? "A" : "" }
        Button("local") { local.toggle() }
      }
      if local { NoteList(part: part).modelContainer(for: Note.self, inMemory: true) } else { NoteList(part: part) }
    }
  }
}
struct NoteList: View {
  @Environment(\.modelContext) private var context
  // `@Query(sort: \Note.title) private var notes: [Note]` and so on, as the macro writes them.
  private var _notes: Query<Note, [Note]> = Query(sort: \Note.title)
  private var notes: [Note] { _notes.wrappedValue }
  private var _pinned: Query<Note, [Note]> = Query(filter: #Predicate<Note> { $0.isPinned })
  private var pinned: [Note] { _pinned.wrappedValue }
  private var _some: Query<Note, [Note]>
  @State private var made = 0
  init(part: String) { _some = Query(FetchDescriptor<Note>(predicate: #Predicate { part.isEmpty || $0.title.contains(part) })) }
  var body: some View {
    VStack(spacing: 6) {
      Text("\(notes.count) notes, \(pinned.count) pinned, \(_some.wrappedValue.count) of the part, error \(_notes.fetchError == nil ? "no" : "yes")")
      ForEach(notes) { n in HStack(spacing: 10) { Text(n.title); Button("pin \(n.title)") { n.isPinned.toggle() } } }
      if let n = notes.first { Editor(note: n) }
      HStack(spacing: 10) {
        Button("add") { for t in ["Pears", "Apples"] { context.insert(Note("\(t) \(made)")) }; made += 1 }
        Button("remove") { if let n = notes.first { context.delete(n) } }
        Button("from another") {
          let container = context.container
          Thread.detachNewThread { let c = ModelContext(container); c.insert(Note("Zebra")); try! c.save() }
        }
      }
    }
  }
}
struct Editor: View {
  @Bindable var note: Note
  var body: some View { Button("edit \(note.title), \(note.isPinned ? "pinned" : "free")") { $note.title.wrappedValue = "Zz " + note.title } }
}

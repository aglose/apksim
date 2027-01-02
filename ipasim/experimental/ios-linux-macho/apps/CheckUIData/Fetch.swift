import CoreData
import SwiftUI

@objc(Entry)
final class Entry: NSManagedObject, Identifiable {
  @NSManaged var title: String
  @NSManaged var kind: String
  @NSManaged var cents: Int64

  static let model: NSManagedObjectModel = {
    func attribute(_ name: String, _ type: NSAttributeType, _ value: Any?) -> NSAttributeDescription {
      let a = NSAttributeDescription()
      a.name = name; a.attributeType = type; a.isOptional = false; a.defaultValue = value
      return a
    }
    let entity = NSEntityDescription()
    entity.name = "Entry"
    entity.managedObjectClassName = NSStringFromClass(Entry.self)
    entity.properties = [attribute("title", .stringAttributeType, ""), attribute("kind", .stringAttributeType, ""), attribute("cents", .integer64AttributeType, 0)]
    let model = NSManagedObjectModel()
    model.entities = [entity]
    return model
  }()
}
enum Store {
  static func container(_ name: String) -> NSPersistentContainer {
    let c = NSPersistentContainer(name: name, managedObjectModel: Entry.model)
    let d = NSPersistentStoreDescription()
    d.type = NSInMemoryStoreType
    c.persistentStoreDescriptions = [d]
    c.loadPersistentStores { _, e in if let e { fatalError("\(e)") } }
    c.viewContext.automaticallyMergesChangesFromParent = true
    return c
  }
  static let shared: NSPersistentContainer = {
    let c = container("shared")
    add([("Rent", "home", -900), ("Bread", "food", -3), ("Salary", "work", 2500), ("Milk", "food", -1)], c.viewContext)
    try! c.viewContext.save()
    return c
  }()
  static let other: NSPersistentContainer = { let c = container("other"); add([("Only", "other", 1)], c.viewContext); return c }()
  static func add(_ all: [(String, String, Int)], _ context: NSManagedObjectContext) {
    for (title, kind, cents) in all { let e = Entry(context: context); e.title = title; e.kind = kind; e.cents = Int64(cents) }
  }
}

struct FetchPage: View {
  @State private var other = false
  @State private var least = -10_000
  @State private var shown = true
  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 10) {
        Button("other context") { other.toggle() }
        Button("least \(least)") { least = least == 0 ? -10_000 : 0 }
        Button("show") { shown.toggle() }
      }
      if shown { EntryList(least: least).environment(\.managedObjectContext, (other ? Store.other : Store.shared).viewContext) }
    }
  }
}
struct EntryList: View {
  @Environment(\.managedObjectContext) private var context
  @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "cents", ascending: false)], animation: .default) private var entries: FetchedResults<Entry>
  @FetchRequest private var some: FetchedResults<Entry>
  @FetchRequest(sortDescriptors: [SortDescriptor(\.title)], predicate: NSPredicate(format: "kind == %@", "food")) private var food: FetchedResults<Entry>
  init(least: Int) { _some = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "cents > %d", least)) }
  var body: some View {
    VStack(spacing: 6) {
      Text("\(entries.count) entries, total \(entries.reduce(0) { $0 + Int($1.cents) }), some \(some.count)")
      Text("food " + food.map(\.title).joined(separator: " "))
      ForEach(entries) { e in Text("\(e.title) \(e.cents)") }
      Named(entry: entries.first)
      HStack(spacing: 10) {
        Button("insert") { Store.add([("Gift", "food", 20)], context) }
        Button("delete") { if let e = entries.last { context.delete(e) } }
        Button("change") { entries.first?.cents += 1 }
        Button("background") { Store.shared.performBackgroundTask { c in Store.add([("Late", "work", 5)], c); try! c.save() } }
      }
      HStack(spacing: 10) {
        Button("expenses") { entries.nsPredicate = entries.nsPredicate == nil ? NSPredicate(format: "cents < 0") : nil }
        Button("by title") { entries.sortDescriptors = [SortDescriptor(\.title, order: .reverse)] }
        Button("by binding") { $entries.wrappedValue.nsSortDescriptors = [NSSortDescriptor(key: "title", ascending: true)] }
      }
    }
  }
}
struct Named: View {
  let entry: Entry?
  var body: some View { if let entry { Observing(entry: entry) } }
  struct Observing: View { @ObservedObject var entry: Entry; var body: some View { Text("first is \(entry.title) \(entry.cents)") } }
}
struct SectionsPage: View {
  @SectionedFetchRequest(sectionIdentifier: \Entry.kind, sortDescriptors: [SortDescriptor(\.kind), SortDescriptor(\.title)]) private var sections: SectionedFetchResults<String, Entry>
  var body: some View {
    VStack(spacing: 6) {
      ForEach(sections) { s in
        Text("[\(s.id)] \(s.count)")
        ForEach(s) { e in Text("- \(e.title)") }
      }
      Button("each its own") { sections.sectionIdentifier = \.title; sections.sortDescriptors = [SortDescriptor(\.title)] }
      Button("without food") { sections.nsPredicate = NSPredicate(format: "kind != 'food'") }
    }
  }
}

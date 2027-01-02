import Foundation
import SwiftData

// Models of the same names in three versions of a schema, by hand as in main.swift.
private struct Mood: Codable, Equatable { var level: Int }  // private: its name has an address in it

enum V1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Item.self, Person.self] }

    final class Item: PersistentModel {
        var persistentBackingData: any BackingData<Item>
        static var schemaMetadata: [Schema.PropertyMetadata] {
            [.init(name: "code", keypath: \Item.code, metadata: Schema.Attribute(.unique)),
             .init(name: "title", keypath: \Item.title),
             .init(name: "mood", keypath: \Item.mood),
             .init(name: "owner", keypath: \Item.owner)]
        }
        var code: String? { get { getValue(forKey: \Item.code) } set { setValue(forKey: \Item.code, to: newValue) } }
        var title: String { get { getValue(forKey: \Item.title) } set { setValue(forKey: \Item.title, to: newValue) } }
        fileprivate var mood: Mood { get { getValue(forKey: \Item.mood) } set { setValue(forKey: \Item.mood, to: newValue) } }
        var owner: Person? { get { getValue(forKey: \Item.owner) } set { setValue(forKey: \Item.owner, to: newValue) } }
        init(backingData: any BackingData<Item>) { persistentBackingData = backingData }
        convenience init(_ title: String, code: String? = nil, level: Int = 0) {
            self.init(backingData: Item.createBackingData())
            self.title = title
            self.code = code
            mood = Mood(level: level)
        }
    }
    // Neither side says that the two are one relationship.
    final class Person: PersistentModel {
        var persistentBackingData: any BackingData<Person>
        static var schemaMetadata: [Schema.PropertyMetadata] {
            [.init(name: "name", keypath: \Person.name),
             .init(name: "items", keypath: \Person.items, defaultValue: [Item]())]
        }
        var name: String { get { getValue(forKey: \Person.name) } set { setValue(forKey: \Person.name, to: newValue) } }
        var items: [Item] { get { getValue(forKey: \Person.items) } set { setValue(forKey: \Person.items, to: newValue) } }
        init(backingData: any BackingData<Person>) { persistentBackingData = backingData }
        convenience init(_ name: String) {
            self.init(backingData: Person.createBackingData())
            self.name = name
        }
    }
}

// Person is gone, `title` has another name, `note` and `count` are new.
enum V2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { [Item.self] }

    final class Item: PersistentModel {
        var persistentBackingData: any BackingData<Item>
        static var schemaMetadata: [Schema.PropertyMetadata] {
            [.init(name: "code", keypath: \Item.code),
             .init(name: "name", keypath: \Item.name, metadata: Schema.Attribute(originalName: "title")),
             .init(name: "note", keypath: \Item.note),
             .init(name: "count", keypath: \Item.count, defaultValue: 3)]
        }
        var code: String? { get { getValue(forKey: \Item.code) } set { setValue(forKey: \Item.code, to: newValue) } }
        var name: String { get { getValue(forKey: \Item.name) } set { setValue(forKey: \Item.name, to: newValue) } }
        var note: String? { get { getValue(forKey: \Item.note) } set { setValue(forKey: \Item.note, to: newValue) } }
        var count: Int { get { getValue(forKey: \Item.count) } set { setValue(forKey: \Item.count, to: newValue) } }
        init(backingData: any BackingData<Item>) { persistentBackingData = backingData }
    }
}

enum Plan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self] }
    static var stages: [MigrationStage] {
        [.custom(fromVersion: V1.self, toVersion: V2.self, willMigrate: { context in
            for item in try context.fetch(FetchDescriptor<V1.Item>()) { item.title += "!" }
        }, didMigrate: { context in
            for item in try context.fetch(FetchDescriptor<V2.Item>()) { item.note = "was \(item.count)" }
            try context.save()
        })]
    }
}

actor Importer: ModelActor {
    nonisolated let modelContainer: ModelContainer
    nonisolated let modelExecutor: any ModelExecutor
    init(_ container: ModelContainer) {
        modelContainer = container
        modelExecutor = DefaultSerialModelExecutor(modelContext: ModelContext(container))
    }
    func add(_ title: String) throws -> PersistentIdentifier {
        let item = V1.Item(title)
        modelContext.insert(item)
        try modelContext.save()
        return item.persistentModelID
    }
    func title(_ id: PersistentIdentifier) -> String? { self[id, as: V1.Item.self]?.title }
}

private func check(_ ok: Bool, _ what: String = "", line: Int = #line) {
    if !ok { fatalError("Stores.swift:\(line) \(what)") }
}

func checkStores() throws {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = ModelConfiguration(url: folder.appendingPathComponent("a.store"))
    let container = try ModelContainer(for: V1.Item.self, configurations: config)
    let context = ModelContext(container)

    // Any number of models may have no value where a value has to be unique.
    for title in ["one", "two", "three"] { context.insert(V1.Item(title)) }
    try context.save()
    // Without an order they come as they were made.
    var titles = try context.fetch(FetchDescriptor<V1.Item>()).map(\.title)
    check(titles == ["one", "two", "three"])

    // A value that is there already: the new model becomes the old one.
    context.insert(V1.Item("first", code: "a", level: 1))
    try context.save()
    let id = try context.fetch(FetchDescriptor<V1.Item>(predicate: #Predicate { $0.code == "a" }))[0].persistentModelID
    context.insert(V1.Item("second", code: "a", level: 2))
    try context.save()
    var same = try context.fetch(FetchDescriptor<V1.Item>(predicate: #Predicate { $0.code == "a" }))
    check(same.count == 1 && same[0].title == "second" && same[0].persistentModelID == id)
    context.insert(V1.Item("later"))
    try context.save()

    // The inverse that nobody declared.
    let ann = V1.Person("Ann")
    context.insert(ann)
    same[0].owner = ann
    check(ann.items.map(\.title) == ["second"])
    ann.items = []
    check(same[0].owner == nil)
    ann.items = [same[0]]
    check(same[0].owner === ann)
    try context.save()

    // Another container on the file sees what this one saves, and the other way round.
    let other = ModelContext(try ModelContainer(for: V1.Item.self, configurations: config))
    var count = try other.fetchCount(FetchDescriptor<V1.Item>())
    check(count == 5)
    context.insert(V1.Item("sixth"))
    try context.save()
    count = try other.fetchCount(FetchDescriptor<V1.Item>())
    check(count == 6)
    other.insert(V1.Item("seventh"))
    try other.save()
    count = try context.fetchCount(FetchDescriptor<V1.Item>())
    check(count == 7)
    // What both add to one relationship stays.
    let annThere = try other.fetch(FetchDescriptor<V1.Person>())[0]
    let mine = V1.Item("mine"), theirs = V1.Item("theirs")
    ann.items.append(mine)
    annThere.items.append(theirs)
    try context.save()
    try other.save()
    titles = try context.fetch(FetchDescriptor<V1.Person>())[0].items.map(\.title).sorted()
    check(titles == ["mine", "second", "theirs"])

    // Two properties of one model, changed in two contexts, are both kept.
    let here = try context.fetch(FetchDescriptor<V1.Item>(predicate: #Predicate { $0.title == "sixth" }))[0]
    let there = try other.fetch(FetchDescriptor<V1.Item>(predicate: #Predicate { $0.title == "sixth" }))[0]
    there.mood = Mood(level: 6)
    try other.save()
    here.code = "six"
    try context.save()
    check(here.mood.level == 6 && here.code == "six")
    count = try other.fetchCount(FetchDescriptor<V1.Item>())
    check(count == 9 && there.mood.level == 6 && there.code == "six")

    // Private and local types keep their description, so the store opens again. This process has the same addresses, so what
    // is in the file is looked at too.
    let text = try String(decoding: Data(contentsOf: config.url), as: UTF8.self)
    check(!text.contains("$"), "an address in the store")

    // Newer versions of the schema.
    let planned = ModelConfiguration(url: folder.appendingPathComponent("b.store"))
    let broken = ModelConfiguration(url: folder.appendingPathComponent("c.store"))
    for copy in [planned, broken] { try FileManager.default.copyItem(at: config.url, to: copy.url) }
    let light = ModelContext(try ModelContainer(for: V2.Item.self, configurations: config))
    let items = try light.fetch(FetchDescriptor<V2.Item>())
    check(items.count == 9 && items[0].name == "one" && items[0].count == 3 && items[0].note == nil)
    check(items.contains { $0.code == "a" && $0.name == "second" })
    let some: [any DataStoreConfiguration] = [config], asked = try ModelContainer(for: Schema([V2.Item.self]), configurations: some)
    check(asked.configurations == [config] && asked.configurations.first?.url == config.url && config.id == config.name)
    let counted = try ModelContext(asked).fetchCount(FetchDescriptor<V2.Item>())
    check(counted == items.count)
    let staged = try ModelContainer(for: Schema(versionedSchema: V2.self), migrationPlan: Plan.self, configurations: planned)
    let after = try ModelContext(staged).fetch(FetchDescriptor<V2.Item>())
    check(after.count == 9 && after[0].name == "one!" && after[0].note == "was 3")
    // An address in a store of an older build does not count as a change.
    let old = text.replacingOccurrences(of: "(local)", with: "(unknown context at $104aabbcc)")
    check(old != text)
    try Data(old.utf8).write(to: broken.url)
    let again = try ModelContext(ModelContainer(for: V1.Item.self, configurations: broken)).fetchCount(FetchDescriptor<V1.Item>())
    check(again == 9)

    let importer = Importer(try ModelContainer(for: V1.Item.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        let id = try await importer.add("from an actor")
        let title = await importer.title(id)
        check(title == "from an actor")
        done.signal()
    }
    check(done.wait(timeout: .now() + 20) == .success)
}

// The main context, for whose autosave nobody hears of an error: what another context saved comes into it without a fetch, and what
// both changed does not keep the rest from being saved.
@MainActor
func checkAutosave() throws {
    func turn(_ what: String, until isDone: () -> Bool) {
        for _ in 0..<500 where !isDone() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        check(isDone(), what)
    }
    let container = try ModelContainer(for: V1.Item.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let main = container.mainContext, writer = ModelContext(container)
    let ann = V1.Person("Ann"), bob = V1.Person("Bob"), item = V1.Item("item"), old = V1.Item("old"), gone = V1.Item("gone")
    for model in [item, old, gone] { main.insert(model) }
    main.insert(ann)
    main.insert(bob)
    try main.save()
    func other(_ title: String) throws -> V1.Item { try writer.fetch(FetchDescriptor<V1.Item>(predicate: #Predicate { $0.title == title }))[0] }
    let theirs = try other("item"), theirOld = try other("old"), theirGone = try other("gone")
    let people = try writer.fetch(FetchDescriptor<V1.Person>())
    theirs.mood = Mood(level: 5)
    try writer.save()
    turn("what another context saved") { item.mood.level == 5 }

    theirs.title = "theirs"
    theirs.owner = people.first { $0.name == "Ann" }
    theirOld.mood = Mood(level: 9)
    writer.delete(theirGone)
    try writer.save()
    item.title = "mine"
    item.owner = bob
    gone.title = "edited"
    main.delete(old)
    let new = V1.Item("new")
    main.insert(new)
    turn("autosave") { !main.hasChanges }
    check(item.title == "mine" && item.mood.level == 5 && gone.modelContext == nil && old.modelContext == nil)
    let titles = try ModelContext(container).fetch(FetchDescriptor<V1.Item>()).map(\.title)
    check(titles == ["mine", "new"], "\(titles)")
    check(item.owner === bob && bob.items.count == 1 && ann.items.isEmpty)
    new.title = "newer"
    turn("autosave after a conflict") { !main.hasChanges }
}

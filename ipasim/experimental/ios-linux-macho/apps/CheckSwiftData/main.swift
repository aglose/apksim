import Foundation
import SwiftData

// A handwritten model for builds with the open-source toolchain.
// swift/fixtures/CheckSwiftDataModel exercises Xcode's @Model and a two-way relationship.
final class Entry: PersistentModel {
    var persistentBackingData: any BackingData<Entry>
    static var schemaMetadata: [Schema.PropertyMetadata] {
        [.init(name: "title", keypath: \Entry.title),
         .init(name: "pinned", keypath: \Entry.pinned, defaultValue: false)]
    }

    var title: String {
        get { getValue(forKey: \Entry.title) }
        set { setValue(forKey: \Entry.title, to: newValue) }
    }

    var pinned: Bool {
        get { getValue(forKey: \Entry.pinned) }
        set { setValue(forKey: \Entry.pinned, to: newValue) }
    }

    init(backingData: any BackingData<Entry>) { persistentBackingData = backingData }
    convenience init(_ title: String) {
        self.init(backingData: Entry.createBackingData())
        self.title = title
    }
}

let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: url) }
let config = ModelConfiguration(url: url)
let store = try ModelContainer(for: Entry.self, configurations: config)
let context = ModelContext(store)
let stale = ModelContext(store)
let staleEntry = Entry("stale")
stale.insert(staleEntry)
let a = Entry("Pears"), b = Entry("Apples")
let ordered = FetchDescriptor<Entry>(sortBy: [SortDescriptor(\Entry.title)])
let pinned = FetchDescriptor<Entry>(predicate: #Predicate { $0.pinned })
var changes = 0, saves = 0
let notifications = NotificationCenter.default
let changed = notifications.addObserver(forName: ModelContext._apxModelsDidChange, object: nil, queue: nil) { _ in changes += 1 }
let saved = notifications.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in saves += 1 }
context.insert(a)
context.insert(b)
a.pinned = true
precondition(context.hasChanges && context.insertedModelsArray.count == 2 && a.modelContext === context)
let pending = try context.fetch(ordered)
precondition(pending.map(\.title) == ["Apples", "Pears"])
try context.save()
precondition(!context.hasChanges && changes >= 3 && saves == 1)
notifications.removeObserver(changed)
notifications.removeObserver(saved)
a.title = "Edited"
precondition(context.changedModelsArray.count == 1)
context.rollback()
precondition(a.title == "Pears")
let reopened = try ModelContainer(for: Entry.self, configurations: config)
let reader = ModelContext(reopened)
let fruits = try reader.fetch(ordered)
let favorites = try reader.fetch(pinned)
precondition(fruits.count == 2 && favorites.count == 1 && favorites[0] === fruits[1])
precondition(favorites[0].persistentModelID == a.persistentModelID)
var page = ordered
page.fetchOffset = 1
page.fetchLimit = 1
let names = try reader.fetch(page).map(\.title)
precondition(names == ["Pears"])
reader.delete(fruits[0])
try reader.save()
let count = try reader.fetchCount(ordered)
precondition(count == 1)
// A new model gets in the way of nobody. The same model changed through another container does.
try stale.save()
let pear = try reader.fetch(pinned)[0]
pear.title = "Pears, ripe"
a.title = "Would clobber a newer store"
try reader.save()
do { try context.save(); fatalError("disk conflict ignored") } catch {}
let last = try ModelContext(ModelContainer(for: Entry.self, configurations: config)).fetch(ordered)
precondition(last.map(\.title) == ["Pears, ripe", "stale"])
// A different writer replacing the file must not be mistaken for a fresh store.
let foreign = Data("unrecognized format".utf8)
try foreign.write(to: url)
do { _ = try ModelContainer(for: Entry.self, configurations: config); fatalError("foreign store accepted") } catch {}
reader.insert(Entry("not saved"))
do { try reader.save(); fatalError("foreign store overwritten") } catch {}
let contents = try Data(contentsOf: url)
precondition(contents == foreign)
print("SwiftData context checks passed")

// The main context and its settings outlive a temporary reference even without a queued autosave.
@MainActor
func checkSharedStore() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    weak var released: ModelContext?
    do {
        let temporary = try ModelContainer(for: Entry.self, configurations: config)
        released = temporary.mainContext
        precondition(released != nil)
        withExtendedLifetime(temporary) {}
    }
    precondition(released == nil, "container and context retained each other")
    let detached = try ModelContainer(for: Entry.self, configurations: config).mainContext
    detached.autosaveEnabled = false
    detached.insert(Entry("Still usable"))
    try detached.save()
    let detachedOwner = detached.container
    precondition(detachedOwner.mainContext === detached)
    let detachedCount = try ModelContext(detachedOwner).fetchCount(ordered)
    precondition(detachedCount == 1)

    let store = try ModelContainer(for: Entry.self, configurations: config)
    store.mainContext.autosaveEnabled = false
    weak var saved = store.mainContext
    precondition(saved != nil && saved === store.mainContext && !store.mainContext.autosaveEnabled)
    let writer = ModelContext(store)
    let first = Entry("First")
    writer.insert(first)
    try writer.save()
    // No intervening fetch by the clean main context.
    store.mainContext.insert(Entry("Second"))
    try store.mainContext.save()
    let names = try writer.fetch(ordered).map(\.title)
    precondition(names == ["First", "Second"])

    let main = store.mainContext
    let entries = try main.fetch(ordered)
    entries[1].pinned = true
    first.title = "First edited"
    try writer.save()
    try main.save()
    precondition(entries[0].title == "First edited", "stale registered instance after merge")
    let combined = try ModelContext(store).fetch(ordered)
    precondition(combined.count == 2 && combined[0].title == "First edited" && combined[1].pinned)

    entries[0].title = "Conflict"
    first.title = "Winner"
    try writer.save()
    do { try main.save(); fatalError("same-row conflict ignored") } catch {}
    precondition(main.hasChanges)
    main.rollback()
    precondition(entries[0].title == "Winner")
    writer.delete(first)
    try writer.save()
    entries[0].title = "Resurrection"
    do { try main.save(); fatalError("deleted object resurrected") } catch {}
    main.rollback()
    precondition(entries[0].modelContext == nil)
}

try MainActor.assumeIsolated { try checkSharedStore() }
print("SwiftData shared store checks passed")
try checkStores()
try MainActor.assumeIsolated { try checkAutosave() }
print("SwiftData store checks passed")

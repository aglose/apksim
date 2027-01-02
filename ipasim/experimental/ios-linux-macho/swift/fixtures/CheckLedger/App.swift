import Foundation
import CoreData
import Combine

@objc(Entry)
final class Entry: NSManagedObject, Identifiable {
    @NSManaged var title: String
    @NSManaged var cents: Int64
    @NSManaged var date: Date

    static let model: NSManagedObjectModel = {
        func attribute(_ name: String, _ type: NSAttributeType, _ value: Any?) -> NSAttributeDescription {
            let a = NSAttributeDescription()
            a.name = name
            a.attributeType = type
            a.isOptional = false
            a.defaultValue = value
            return a
        }
        let entity = NSEntityDescription()
        entity.name = "Entry"
        entity.managedObjectClassName = NSStringFromClass(Entry.self)
        entity.properties = [attribute("title", .stringAttributeType, ""), attribute("cents", .integer64AttributeType, 0),
                             attribute("date", .dateAttributeType, Date(timeIntervalSince1970: 0))]
        let model = NSManagedObjectModel()
        model.entities = [entity]
        return model
    }()
}

// Ledger's data path, exercised even when SwiftUI's @FetchRequest is absent.
@main
struct CheckLedger {
    static func main() throws {
        let container = NSPersistentContainer(name: "Ledger", managedObjectModel: Entry.model)
        let store = NSPersistentStoreDescription()
        store.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [store]
        try load(container)
        try exercise(container)

        let disk = NSPersistentContainer(name: "Ledger", managedObjectModel: Entry.model)
        try load(disk)
        let request = NSFetchRequest<Entry>(entityName: "Entry")
        request.sortDescriptors = [NSSortDescriptor(key: "cents", ascending: false)]
        let existing = try disk.viewContext.fetch(request)
        if existing.isEmpty {
            try exercise(disk)
            print("Ledger saved")
        } else {
            precondition(existing.map(\.title) == ["Salary", "Bread"])
            precondition(existing.map(\.cents) == [250_000, -360])
            print("Ledger reloaded")
        }
    }

    static func load(_ container: NSPersistentContainer) throws {
        var loaded = false
        container.loadPersistentStores { _, error in
            precondition(error == nil)
            loaded = true
        }
        precondition(loaded)
    }

    static func exercise(_ container: NSPersistentContainer) throws {
        let writer = container.newBackgroundContext()
        writer.performAndWait {
            for (title, cents) in [("Rent", -90_000), ("Salary", 250_000), ("Bread", -340)] {
                let entry = Entry(context: writer)
                entry.title = title
                entry.date = Date(timeIntervalSince1970: 88)
                entry.cents = Int64(cents)
            }
            try! writer.save()
        }
        let reader = container.viewContext
        let request = NSFetchRequest<Entry>(entityName: "Entry")
        request.sortDescriptors = [NSSortDescriptor(key: "cents", ascending: false)]
        request.predicate = NSPredicate(format: "cents < %d", 0)
        let expenses = try reader.fetch(request)
        precondition(expenses.map(\.title) == ["Bread", "Rent"])
        precondition(expenses[0].date.timeIntervalSince1970 == 88)
        var old: [Int64] = []
        let token = expenses[0].objectWillChange.sink { old.append(expenses[0].cents) }
        expenses[0].cents = -360
        token.cancel()
        precondition(old.first == -340)
        reader.delete(expenses[1])
        try reader.save()
        let count = try reader.count(for: request)
        precondition(count == 1)
        print("Ledger data passed")
    }
}

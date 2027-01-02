import CoreData
import SwiftUI

// Core Data with a model that is made in code, a class for its entity, and @FetchRequest.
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

final class Storage: ObservableObject {
    let container = NSPersistentContainer(name: "Ledger", managedObjectModel: Entry.model)
    @Published private(set) var problem: String?

    init() {
        container.loadPersistentStores { [weak self] _, error in self?.problem = error?.localizedDescription }
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    /// Off the main thread; the list hears of it by the merge.
    func importSamples() {
        container.performBackgroundTask { context in
            for (title, cents) in [("Rent", -90_000), ("Salary", 250_000), ("Bread", -340)] {
                let e = Entry(context: context)
                e.title = title
                e.cents = Int64(cents)
                e.date = Date()
            }
            try? context.save()
        }
    }
}

@main
struct LedgerApp: App {
    @StateObject private var storage = Storage()

    var body: some Scene {
        WindowGroup {
            EntryList()
                .environment(\.managedObjectContext, storage.container.viewContext)
                .environmentObject(storage)
        }
    }
}

struct EntryList: View {
    @Environment(\.managedObjectContext) private var context
    @EnvironmentObject private var storage: Storage
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "cents", ascending: false)], animation: .default) private var entries: FetchedResults<Entry>
    @State private var onlyExpenses = false

    private var total: Decimal { entries.reduce(0) { $0 + Decimal($1.cents) } / 100 }

    var body: some View {
        NavigationView {
            List {
                if let problem = storage.problem { Text(problem) }
                Toggle("Only Expenses", isOn: $onlyExpenses)
                    .onChange(of: onlyExpenses) { isOn in
                        entries.nsPredicate = isOn ? NSPredicate(format: "cents < %d", 0) : nil
                    }
                ForEach(entries) { entry in
                    HStack {
                        Text(entry.title)
                        Spacer()
                        Text(Decimal(entry.cents) / 100, format: .currency(code: "EUR"))
                    }
                }
                .onDelete { offsets in
                    offsets.map { entries[$0] }.forEach(context.delete)
                    try? context.save()
                }
                Text("Total \(total.formatted(.currency(code: "EUR")))")
            }
            .navigationTitle("Ledger")
            .toolbar { Button("Import", action: storage.importSamples) }
        }
        .navigationViewStyle(.stack)
    }
}

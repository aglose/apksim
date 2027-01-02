import CoreData
import WidgetKit

@objc(Habit)
final class Habit: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var name: String
    @NSManaged var colorName: String
    @NSManaged var goal: Int16
    @NSManaged var createdAt: Date
    @NSManaged var reminder: Date?
    @NSManaged var checks: Set<Check>

    override func awakeFromInsert() {
        super.awakeFromInsert()
        id = UUID()
        createdAt = .now
    }

    var days: Set<Date> { Set(checks.map(\.day)) }

    func isDone(on day: Date) -> Bool { checks.contains { $0.day == day } }

    func streak(until today: Date, calendar: Calendar = .current) -> Int {
        let days = days
        var day = days.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        var length = 0
        while days.contains(day) {
            length += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return length
    }
}

@objc(Check)
final class Check: NSManagedObject {
    @NSManaged var day: Date
    @NSManaged var habit: Habit?
}

@MainActor
final class HabitStore {
    static let shared = HabitStore()
    let container: NSPersistentContainer

    init(inMemory: Bool = false) {
        container = NSPersistentContainer(name: "Streaks", managedObjectModel: Self.model)
        if inMemory { container.persistentStoreDescriptions.first?.url = URL(filePath: "/dev/null") }
        container.loadPersistentStores { _, error in
            if let error { fatalError("The store cannot be opened: \(error)") }
        }
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    func save() {
        let context = container.viewContext
        guard context.hasChanges else { return }
        do {
            try context.save()
            try WidgetSnapshot(context: context).write()
            WidgetCenter.shared.reloadTimelines(ofKind: "Streaks")
        } catch {
            context.rollback()
        }
    }

    func toggle(_ habit: Habit, on day: Date) {
        let context = container.viewContext
        if let check = habit.checks.first(where: { $0.day == day }) {
            context.delete(check)
        } else {
            let check = Check(context: context)
            check.day = day
            check.habit = habit
        }
        save()
    }

    /// Three weeks of history, written on a background context as an import would.
    func importSamples(today: Date) async throws {
        try await container.performBackgroundTask { context in
            let calendar = Calendar.current
            for (name, color, goal, pattern) in [("Read", "blue", 7, 1), ("Run", "orange", 3, 2), ("Stretch", "green", 5, 3)] {
                let habit = Habit(context: context)
                habit.name = name
                habit.colorName = color
                habit.goal = Int16(goal)
                for back in stride(from: pattern, through: 20, by: pattern) {
                    let check = Check(context: context)
                    check.day = calendar.date(byAdding: .day, value: -back, to: today)!
                    check.habit = habit
                }
            }
            try context.save()
        }
    }

    private static let model: NSManagedObjectModel = {
        func attribute(_ name: String, _ type: NSAttributeDescription.AttributeType, optional: Bool = false, default value: Any? = nil) -> NSAttributeDescription {
            let made = NSAttributeDescription()
            made.name = name
            made.type = type
            made.isOptional = optional
            made.defaultValue = value
            return made
        }
        let habit = NSEntityDescription()
        habit.name = "Habit"
        habit.managedObjectClassName = "Habit"
        let check = NSEntityDescription()
        check.name = "Check"
        check.managedObjectClassName = "Check"
        let checks = NSRelationshipDescription()
        checks.name = "checks"
        checks.destinationEntity = check
        checks.deleteRule = .cascadeDeleteRule
        let owner = NSRelationshipDescription()
        owner.name = "habit"
        owner.destinationEntity = habit
        owner.maxCount = 1
        owner.deleteRule = .nullifyDeleteRule
        checks.inverseRelationship = owner
        owner.inverseRelationship = checks
        habit.properties = [attribute("id", .uuid), attribute("name", .string, default: ""), attribute("colorName", .string, default: "blue"),
                            attribute("goal", .integer16, default: 7), attribute("createdAt", .date), attribute("reminder", .date, optional: true), checks]
        check.properties = [attribute("day", .date), owner]
        let model = NSManagedObjectModel()
        model.entities = [habit, check]
        return model
    }()
}

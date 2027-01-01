import CoreData
import SwiftUI
import WidgetKit

/// What the app leaves in the shared defaults for the widget, which cannot open the store.
struct WidgetSnapshot: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var color: String
        var streak: Int
        var isDone: Bool
    }

    static let defaults = UserDefaults(suiteName: "group.dev.apksim.Streaks") ?? .standard
    var rows: [Row]

    init(rows: [Row]) { self.rows = rows }

    init(context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<Habit>(entityName: "Habit")
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Habit.name, ascending: true)]
        let today = Calendar.current.startOfDay(for: .now)
        rows = try context.fetch(request).map {
            Row(id: $0.id, name: $0.name, color: $0.colorName, streak: $0.streak(until: today), isDone: $0.isDone(on: today))
        }
    }

    func write() throws { Self.defaults.set(try JSONEncoder().encode(self), forKey: "snapshot") }

    static func read() -> WidgetSnapshot? {
        defaults.data(forKey: "snapshot").flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

struct StreakEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var relevance: TimelineEntryRelevance? { TimelineEntryRelevance(score: Float(snapshot.rows.count { !$0.isDone })) }
}

/// Now, and midnight, when everything is open again.
func streakTimeline(now: Date, calendar: Calendar = .current) -> [StreakEntry] {
    let snapshot = WidgetSnapshot.read() ?? WidgetSnapshot(rows: [])
    var tomorrow = snapshot
    for i in tomorrow.rows.indices { tomorrow.rows[i].isDone = false }
    let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    return [StreakEntry(date: now, snapshot: snapshot), StreakEntry(date: midnight, snapshot: tomorrow)]
}

struct StreakWidgetView: View {
    let entry: StreakEntry

    var body: some View {
        VStack(alignment: .leading) {
            ForEach(entry.snapshot.rows.prefix(3)) { row in
                Label("\(row.name): \(row.streak)", systemImage: row.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(HabitColor(rawValue: row.color)?.color ?? .gray)
            }
            if entry.snapshot.rows.isEmpty { Text("Nothing to show yet") }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
    }
}

enum HabitColor: String, CaseIterable, Identifiable {
    case blue, orange, green, purple
    var id: Self { self }
    var color: Color {
        switch self {
        case .blue: .blue
        case .orange: .orange
        case .green: .green
        case .purple: .purple
        }
    }
}

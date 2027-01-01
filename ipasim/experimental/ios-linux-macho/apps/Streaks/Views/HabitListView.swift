import CoreData
import SwiftUI

struct HabitListView: View {
    @EnvironmentObject private var router: Router
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [SortDescriptor(\Habit.createdAt), SortDescriptor(\.name)], animation: .default)
    private var habits: FetchedResults<Habit>
    @AppStorage("sortsByName") private var sortsByName = false
    @State private var search = ""
    @State private var isAdding = false
    @State private var showsWidget = false
    @State private var isImporting = false
    private let today = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack(path: $router.path) {
            List {
                if !habits.isEmpty {
                    Section {
                        ProgressHeader(done: habits.count { $0.isDone(on: today) }, total: habits.count)
                    }
                }
                Section("Today") {
                    ForEach(habits) { habit in
                        NavigationLink(value: habit.id) { HabitRow(habit: habit, today: today) }
                    }
                    .onDelete { offsets in
                        offsets.map { habits[$0] }.forEach(context.delete)
                        HabitStore.shared.save()
                    }
                }
            }
            .overlay { if habits.isEmpty && search.isEmpty { empty } }
            .searchable(text: $search)
            .onChange(of: search) { _, text in
                habits.nsPredicate = text.isEmpty ? nil : NSPredicate(format: "name CONTAINS[cd] %@", text)
            }
            .onChange(of: sortsByName, initial: true) { _, byName in
                habits.sortDescriptors = byName ? [SortDescriptor(\.name)] : [SortDescriptor(\.createdAt), SortDescriptor(\.name)]
            }
            .navigationTitle("Streaks")
            .navigationDestination(for: UUID.self) { id in
                if let habit = habits.first(where: { $0.id == id }) { HabitDetailView(habit: habit, today: today) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Toggle("Sort by Name", isOn: $sortsByName)
                        Button("Show Widget") { showsWidget = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("New Habit", systemImage: "plus") { isAdding = true } }
            }
            .sheet(isPresented: $isAdding) { HabitEditor() }
            .sheet(isPresented: $showsWidget) { WidgetPreview().presentationDetents([.height(320)]) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Habits", systemImage: "leaf")
        } description: {
            Text("Start with something small.")
        } actions: {
            Button("Load Examples") {
                isImporting = true
                Task {
                    try? await HabitStore.shared.importSamples(today: today)
                    isImporting = false
                }
            }
            .disabled(isImporting)
        }
    }
}

struct HabitRow: View {
    @ObservedObject var habit: Habit
    let today: Date

    var body: some View {
        if habit.managedObjectContext != nil {
            HStack {
                Button {
                    withAnimation(.spring(duration: 0.3)) { HabitStore.shared.toggle(habit, on: today) }
                } label: {
                    Image(systemName: habit.isDone(on: today) ? "checkmark.circle.fill" : "circle").font(.title2)
                }
                .buttonStyle(.borderless)
                .tint(HabitColor(rawValue: habit.colorName)?.color)
                .accessibilityLabel(habit.isDone(on: today) ? "Undo \(habit.name)" : "Check \(habit.name)")
                VStack(alignment: .leading) {
                    Text(habit.name)
                    Text("^[\(habit.streak(until: today)) day](inflect: true)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                WeekDots(days: habit.days, today: today, color: HabitColor(rawValue: habit.colorName)?.color ?? .gray)
                    .frame(width: 84, height: 12)
            }
        }
    }
}

struct ProgressHeader: View {
    let done: Int
    let total: Int

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Ring(fraction: 1).stroke(.quaternary, style: StrokeStyle(lineWidth: 8))
                Ring(fraction: Double(done) / Double(max(total, 1)))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
            .frame(width: 56, height: 56)
            Text("\(done) of \(total) done").font(.headline)
        }
        .animation(.easeOut, value: done)
        .accessibilityElement(children: .combine)
    }
}

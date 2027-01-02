import SwiftUI

struct HabitDetailView: View {
    @ObservedObject var habit: Habit
    let today: Date
    @State private var next: Date?
    @State private var note = ""
    @State private var isEditing = false

    private var color: Color { HabitColor(rawValue: habit.colorName)?.color ?? .gray }
    private var weeks: [Int] {
        let days = habit.days
        return (0..<4).reversed().map { back in
            (0..<7).count { days.contains(day(-(back * 7 + $0))) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Last three weeks").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach((0..<21).reversed(), id: \.self) { back in dayCell(day(-back)) }
                }
                Text("By week").font(.headline)
                WeekChart(weeks: weeks, goal: Int(habit.goal), color: color).frame(height: 160)
                Trend(values: weeks.map { Double($0) / 7 }, color: color).frame(height: 60)
                GroupBox("Reminder") {
                    VStack(alignment: .leading, spacing: 10) {
                        if let next { Text("Next at \(next, format: .dateTime.hour().minute())") } else { Text("None set") }
                        HStack {
                            Button("Remind Me Now") { remindNow() }.buttonStyle(.bordered)
                            if !note.isEmpty { Text(note).font(.caption) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle(habit.name)
        .toolbar { Button("Edit") { isEditing = true } }
        .sheet(isPresented: $isEditing) { HabitEditor(habit: habit) }
        .task(id: habit.reminder) { next = await Reminders.next(id: habit.id) }
    }

    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }

    private func dayCell(_ day: Date) -> some View {
        let isDone = habit.isDone(on: day)
        return Button { HabitStore.shared.toggle(habit, on: day) } label: {
            Text(day, format: .dateTime.day())
                .font(.caption)
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(isDone ? .white : .primary)
                .background(isDone ? color : Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { if day == today { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day == today ? "today" : day.formatted(.dateTime.month().day()))
        .accessibilityValue(isDone ? "done" : "open")
    }

    private func remindNow() {
        Task {
            do {
                try await Reminders.remindSoon(id: habit.id, name: habit.name)
                note = "Coming"
            } catch { note = "Not allowed" }
        }
    }
}

struct HabitEditor: View {
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    private let habit: Habit?
    @State private var name: String
    @State private var color: HabitColor
    @State private var goal: Double
    @State private var reminds: Bool
    @State private var time: Date
    @State private var problem: String?

    init(habit: Habit? = nil) {
        self.habit = habit
        _name = State(initialValue: habit?.name ?? "")
        _color = State(initialValue: habit.flatMap { HabitColor(rawValue: $0.colorName) } ?? .blue)
        _goal = State(initialValue: Double(habit?.goal ?? 7))
        _reminds = State(initialValue: habit?.reminder != nil)
        _time = State(initialValue: habit?.reminder ?? Calendar.current.date(bySettingHour: 8, minute: 15, second: 0, of: .now)!)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Picker("Color", selection: $color) {
                    ForEach(HabitColor.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                Section {
                    Slider(value: $goal, in: 1...7, step: 1) { Text("Goal") } minimumValueLabel: { Text("1") } maximumValueLabel: { Text("7") }
                } header: {
                    Text("Goal: \(Int(goal)) times a week")
                }
                Section("Reminder") {
                    Toggle("Remind Me", isOn: $reminds)
                    if reminds { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute) }
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle(habit == nil ? "New Habit" : "Edit Habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(name.isEmpty) }
            }
        }
    }

    private func save() async {
        let habit = habit ?? Habit(context: context)
        habit.name = name
        habit.colorName = color.rawValue
        habit.goal = Int16(goal)
        habit.reminder = reminds ? time : nil
        if reminds {
            do {
                try await Reminders.schedule(id: habit.id, name: name, at: Calendar.current.dateComponents([.hour, .minute], from: time))
            } catch {
                habit.reminder = nil
                problem = "Notifications are not allowed."
            }
        } else {
            Reminders.cancel(id: habit.id)
        }
        HabitStore.shared.save()
        if problem == nil { dismiss() }
    }
}

struct WidgetPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(streakTimeline(now: .now), id: \.date) { entry in
                Text(Calendar.current.isDateInToday(entry.date) ? "Now" : "After midnight").font(.headline)
                StreakWidgetView(entry: entry)
            }
        }
        .padding()
    }
}

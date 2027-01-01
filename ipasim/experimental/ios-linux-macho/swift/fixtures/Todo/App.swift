import SwiftUI

// SwiftUI as iOS 17 has it: NavigationStack with values, @Observable, @Bindable and an environment of the app's own.
@main
struct TodoApp: App {
    @State private var store = TodoStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(\.compactRows, false)
        }
    }
}

private struct CompactRowsKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var compactRows: Bool {
        get { self[CompactRowsKey.self] }
        set { self[CompactRowsKey.self] = newValue }
    }
}

struct RootView: View {
    @State private var tab = Tab.tasks
    enum Tab: Hashable { case tasks, stats }

    var body: some View {
        TabView(selection: $tab) {
            TaskList()
                .tabItem { Label("Tasks", systemImage: "checklist") }
                .tag(Tab.tasks)
            StatsView(tab: $tab)
                .tabItem { Label("Stats", systemImage: "chart.bar") }
                .tag(Tab.stats)
        }
    }
}

struct TaskList: View {
    @Environment(TodoStore.self) private var store
    @State private var path = NavigationPath()
    @State private var isAdding = false
    @State private var search = ""

    private var found: [TodoItem] {
        search.isEmpty ? store.visible : store.visible.filter { $0.title.localizedStandardContains(search) }
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            List {
                Picker("Show", selection: $store.filter) {
                    ForEach(TodoStore.Filter.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                ForEach(found) { item in
                    NavigationLink(value: item) { TaskRow(item: item) }
                        .swipeActions(edge: .leading) {
                            Button(item.isDone ? "Reopen" : "Finish") { store.toggle(item) }
                                .tint(.green)
                        }
                }
                .onDelete { offsets in
                    let gone = Set(offsets.map { found[$0].id })
                    withAnimation { store.items.removeAll { gone.contains($0.id) } }
                }
            }
            .overlay {
                if found.isEmpty { ContentUnavailableView("Nothing Here", systemImage: "tray", description: Text("Try another filter.")) }
            }
            .searchable(text: $search)
            .navigationTitle("Tasks")
            .navigationDestination(for: TodoItem.self) { item in
                if let i = store.items.firstIndex(where: { $0.id == item.id }) {
                    TaskEditor(item: $store.items[i])
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Task", systemImage: "plus") { isAdding = true }
                }
                ToolbarItem(placement: .bottomBar) {
                    Text("\(store.openMinutes) minutes left")
                }
            }
            .sheet(isPresented: $isAdding) {
                AddTask { path.append($0) }
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

struct TaskRow: View {
    let item: TodoItem
    @Environment(TodoStore.self) private var store
    @Environment(\.compactRows) private var isCompact

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button {
                withAnimation(.snappy) { store.toggle(item) }
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isDone ? "Reopen \(item.title)" : "Finish \(item.title)")
            VStack(alignment: .leading) {
                Text(item.title)
                    .strikethrough(item.isDone)
                if !isCompact {
                    Text("\(item.minutes) min, \(String(localized: item.priority.title))")
                        .font(.caption)
                        .foregroundStyle(item.priority > .normal ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
        }
    }
}

struct TaskEditor: View {
    @Binding var item: TodoItem
    @State private var hasDate = false

    var body: some View {
        Form {
            TextField("Title", text: $item.title)
            Toggle("Done", isOn: $item.isDone)
            Picker("Priority", selection: $item.priority) {
                ForEach(TodoItem.Priority.allCases) { Text($0.title) }
            }
            Stepper("\(item.minutes) minutes", value: $item.minutes, in: 5...240, step: 5)
            Toggle("Due Date", isOn: $hasDate.animation())
                .onChange(of: hasDate) { _, isOn in item.due = isOn ? .now : nil }
            if let due = Binding($item.due) {
                DatePicker("Due", selection: due, displayedComponents: .date)
            }
            LabeledContent("Number", value: "\(item.id)")
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AddTask: View {
    let added: (TodoItem) -> Void
    @Environment(TodoStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var problem: TodoError?
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("What is to be done?", text: $title, axis: .vertical)
                    .focused($isFocused)
            }
            .navigationTitle("New Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Create", action: create) }
            }
            .alert(isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }), error: problem) {
                Button("OK") {}
            }
            .defaultFocus($isFocused, true)
        }
    }

    private func create() {
        do {
            let item = try store.add(title)
            dismiss()
            added(item)
        } catch {
            problem = error as? TodoError
        }
    }
}

struct StatsView: View {
    @Binding var tab: RootView.Tab
    @Environment(TodoStore.self) private var store

    var body: some View {
        let done = store.items.filter(\.isDone).count
        VStack(spacing: 16) {
            Gauge(value: Double(done), in: 0...Double(max(store.items.count, 1))) { Text("Progress") }
            ProgressView("\(done) of \(store.items.count) done", value: Double(done), total: Double(max(store.items.count, 1)))
            Text(store.items.map(\.title), format: .list(type: .and))
            Grid(alignment: .leading) {
                ForEach(TodoItem.Priority.allCases) { p in
                    GridRow {
                        Text(p.title)
                        Text(store.items.count { $0.priority == p }, format: .number).gridColumnAlignment(.trailing)
                    }
                }
            }
            Button("Back to the Tasks") { tab = .tasks }
        }
        .padding()
    }
}

#Preview { RootView().environment(TodoStore()) }

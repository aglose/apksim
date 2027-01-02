import SwiftUI

struct Item: Identifiable, Hashable { let id: Int; var name: String }

struct EditedRows: View {
  @State private var items = (1 ... 4).map { Item(id: $0, name: "row \($0)") }
  @State private var mode = EditMode.inactive
  var body: some View {
    VStack {
      Text("all " + items.map { "\($0.id)" }.joined(separator: " "))
      Text("first " + (items.first?.name ?? ""))
      Button("edit") { mode = .active }
      List($items, editActions: [.delete, .move]) { $i in Button(i.name) { i.name += "!" } }.environment(\.editMode, $mode)
      List($items) { $i in TextField("name", text: $i.name) }
    }
  }
}

struct SelectionMenus: View {
  @State private var chosen: Set<String> = []
  @State private var done = "nothing"
  var body: some View {
    VStack {
      Text("done " + done)
      Button("choose two") { chosen = ["a", "b"] }
      List(["a", "b", "c"], id: \.self, selection: $chosen) { Text("row " + $0) }
        .contextMenu(forSelectionType: String.self) { s in
          Button("Mark") { done = "mark " + s.sorted().joined() }
        } primaryAction: { done = "open " + $0.sorted().joined() }
    }
  }
}

struct TitleMenu: View {
  @State private var name = "Plan"
  var body: some View {
    NavigationStack {
      Text("page of " + name).navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu { Button("Rename") { name = "Other" } }
        .toolbar(id: "bar") { ToolbarItem(id: "one", placement: .topBarTrailing) { Button("one") {} } }
    }
  }
}

struct Sets: View {
  var body: some View {
    VStack(spacing: 20) {
      Rectangle().subtracting(Rectangle().scale(0.5)).fill(.red).frame(width: 100, height: 100)
      Circle().offset(x: -25).intersection(Circle().offset(x: 25)).fill(.red).frame(width: 100, height: 100)
      Rectangle().size(width: 50, height: 100).union(Rectangle().size(width: 100, height: 50)).fill(.red).frame(width: 100, height: 100)
      Rectangle().symmetricDifference(Rectangle().size(width: 50, height: 50)).fill(.red).frame(width: 100, height: 100)
      Text("sets")
    }
  }
}

struct Suggest: View {
  @State private var text = ""
  var body: some View {
    NavigationStack {
      Text("text \(text)").navigationTitle("Kinds")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always)) { Text("Apple").searchCompletion("apple") }
    }
  }
}

struct Columns: View {
  @State private var isShown = false
  @State private var columns = NavigationSplitViewVisibility.all
  var body: some View {
    NavigationSplitView(columnVisibility: $columns) { Text("one") } content: { Button("fewer") { columns = .doubleColumn } } detail: {
      VStack { Text("the detail"); Button("inspect") { isShown.toggle() } }.inspector(isPresented: $isShown) { Text("inspected").inspectorColumnWidth(200) }
    }
  }
}

/// Larger than what an existential holds in itself.
struct Choice { var name: String, place: String, count: Int, then: Int }
struct ChoiceKey: FocusedValueKey { typealias Value = Choice }
extension FocusedValues { var choice: Choice? { get { self[ChoiceKey.self] } set { self[ChoiceKey.self] = newValue } } }
/// Who reads what a view inside of it offers is not told again by a value that is the same.
struct Offered: View {
  @FocusedValue(\.choice) private var choice
  @State private var count = 1
  var body: some View {
    let _ = print("offered body")
    VStack { Text("offered \(choice?.count ?? 0)"); Button("more") { count += 1 } }.focusedSceneValue(\.choice, Choice(name: "a", place: "b", count: count, then: 0))
  }
}

import SwiftUI

struct Person: Identifiable { var id: String { name }; let name: String, age: Int, town: String; var under: [Person]? = nil }
private let all = [Person(name: "Cleo", age: 31, town: "Rome"), Person(name: "Ann", age: 52, town: "Oslo"), Person(name: "Bo", age: 9, town: "Lima")]

/// On an iPad all columns under their headers, on an iPhone the first one.
struct People: View {
  @State private var order = [KeyPathComparator(\Person.name)]
  @State private var picked = Set<String>()
  @State private var columns = TableColumnCustomization<Person>()
  @State private var editing = EditMode.inactive
  var body: some View {
    VStack(spacing: 0) {
      Table(all.sorted(using: order), selection: $picked, sortOrder: $order, columnCustomization: $columns) {
        TableColumn("Name", value: \.name)
        TableColumn("Age", value: \.age) { Text("\($0.age) years") }.width(120).alignment(.numeric)
        TableColumn("Town", value: \.town).width(min: 100).customizationID("town")
      }
      Text("picked \(picked.sorted().joined(separator: " ")), by \(order.map { $0.order == .forward ? "up" : "down" }.joined(separator: " "))")
      Button("Pick") { editing = editing == .active ? .inactive : .active }
      Button("No towns") { columns[visibility: "town"] = columns[visibility: "town"] == .hidden ? .automatic : .hidden }
    }
    .environment(\.editMode, $editing)
  }
}
struct Tree: View {
  @State private var isOpen = false
  private let family = [Person(name: "Old", age: 80, town: "Bern", under: [Person(name: "Mid", age: 50, town: "Bern", under: [Person(name: "Young", age: 20, town: "Kiel")])]), Person(name: "Solo", age: 40, town: "Nice")]
  var body: some View {
    VStack(spacing: 0) {
      Table(family, children: \.under) {
        TableColumn("Name", value: \.name)
        TableColumn("Age") { Text("aged \($0.age)") }
      }
      Table(of: Person.self) {
        TableColumn("Name", value: \.name)
        if isOpen { TableColumn("Town", value: \.town) }
      } rows: {
        DisclosureTableRow(all[0], isExpanded: $isOpen) { ForEach(all.dropFirst()) }
        TableRow(Person(name: "Last", age: 1, town: "Bonn"))
      }
      .tableColumnHeaders(.hidden)
      Text("open \(isOpen ? "yes" : "no")")
    }
  }
}
/// Two views beside each other, along the longer side.
struct Halves: View {
  let isOver: Bool
  @State private var isInspected = false
  var body: some View {
    let v = ArrangementView {
      Color.red.overlay { Text("first") }.splitArrangementLayoutRatio(0.25).accessibilityElement(children: .combine).accessibilityIdentifier("first")
    } secondary: { Color.blue.overlay { Text("second") }.accessibilityElement(children: .combine).accessibilityIdentifier("second") }
    if isOver { v.arrangementViewStyle(.overlay) } else { v.arrangementViewStyle(.split.axes(.vertical)) }
  }
}

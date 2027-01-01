import SwiftUI

/// A list that begins at its end and gets older rows above what is read.
struct HistoryStart: View {
  @State private var rows = Array(100 ..< 130)
  var body: some View { NavigationLink("Read") { History(rows: $rows) } }
}
struct History: View {
  @Binding var rows: [Int]
  @State private var at: Int?
  @State private var tops = 0
  private var days: [Int] { Array(rows[0] / 8 ... rows.last! / 8) }
  var body: some View {
    ScrollView {
      LazyVStack(pinnedViews: .sectionHeaders) {
        if rows[0] > 0 { Text("the top").padding().onAppear { tops += 1 } }
        ForEach(days, id: \.self) { day in
          Section {
            ForEach(rows.filter { $0 / 8 == day }, id: \.self) { Text("line \($0)").frame(height: $0 % 3 == 0 ? 90 : 50) }
          } header: { Text("day \(day)") }
        }
      }
      .scrollTargetLayout()
      .padding(.horizontal)
    }
    .defaultScrollAnchor(.bottom)
    .scrollPosition(id: $at, anchor: .bottom)
    .navigationTitle("history.title")
    .safeAreaInset(edge: .bottom) {
      HStack {
        Text("at \(at ?? 0), top seen \(tops)")
        Button("Older") { rows.insert(contentsOf: rows[0] - 20 ..< rows[0], at: 0) }
      }
    }
  }
}

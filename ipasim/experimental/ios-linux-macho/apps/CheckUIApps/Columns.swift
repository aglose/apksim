import SwiftUI

/// One column at a time, with a selection of several: a tap chooses one, and the app closes the page by taking that back.
struct Columns: View {
  @State private var picked: Set<Int> = []
  @State private var column = NavigationSplitViewColumn.content
  @State private var liked = 0
  var body: some View {
    NavigationSplitView(preferredCompactColumn: $column) { Text("the first column") } content: {
      List(1 ..< 9, id: \.self, selection: $picked) { n in
        Text("letter \(n)").frame(height: 60).swipeActions(edge: .leading) { Button("Like") { liked += 1 } }
          .contextMenu { Button("Like \(n) a lot") { liked += 10 } }
      }
      .navigationTitle("Letters \(liked)")
      .toolbar { EditButton() }
    } detail: {
      VStack {
        Text("shows \(picked.sorted().map(String.init).joined(separator: "+"))")
        Button("Throw away") { picked = [] }
      }
    }
  }
}

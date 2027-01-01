// Sections: what stands after their rows, how far they are from the edges, and their letters at the side.
import SwiftUI

struct Sections: View {
  @State private var added = 0
  var body: some View {
    List {
      Section("Near") { ForEach(0 ... added, id: \.self) { Text("near \($0)") } }
        .sectionActions { Button("Add near") { added += 1 } }
        .listSectionMargins(.horizontal, 60)
      Section("Usual") { Text("usual"); Text("moved").listRowInsets(.leading, 50) }
    }
  }
}
struct Letters: View {
  private let all = ["A", "B", "C", "D", "E", "F"]
  var body: some View {
    List { ForEach(all, id: \.self) { l in Section(l) { ForEach(0 ..< 10) { Text("\(l) row \($0)") } }.sectionIndexLabel(l) } }.listStyle(.plain)
  }
}

import SwiftUI

struct Tokens: View {
  struct Fruit: Identifiable, Equatable { let id: String }
  @State private var text = ""
  @State private var tokens = [Fruit(id: "Fig")]
  var body: some View {
    NavigationStack {
      List {
        Text("text '\(text)' tokens \(tokens.map(\.id).joined(separator: ","))")
        Button("Add lime") { tokens.append(Fruit(id: "Lime")) }
      }
      .navigationTitle("Tokens")
      .searchable(text: $text, tokens: $tokens, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find fruit") { Label($0.id, systemImage: "leaf") }
      .searchSuggestions { if !text.isEmpty { Text("Take plum").searchCompletion(Fruit(id: "Plum")) } }
    }
  }
}

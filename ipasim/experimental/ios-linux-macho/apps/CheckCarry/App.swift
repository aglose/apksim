// What a drag shows under the finger and presses on its way, items that come between the rows of a List, and what the button of a tab can carry, take and show. Then menus
// that stay open, and symbols that come and go.
import SwiftUI
import UniformTypeIdentifiers

@main struct CarryApp: App { var body: some Scene { WindowGroup { Page() } } }

struct Page: View {
  @State private var rows = ["one", "two", "three"]
  @State private var words = ["alpha", "beta"]
  @State private var taken = "nothing"
  @State private var isOpen = false
  @State private var presses = 0
  @State private var stiff = 0
  var body: some View {
    TabView {
      Tab("Rows", systemImage: "list.bullet") {
        VStack(spacing: 8) {
          Text("rows \(rows.joined(separator: " ")), words \(words.joined(separator: " "))")
          Text("taken \(taken)")
          Text("box").frame(width: 120, height: 40).background(.gray).draggable("boxed") {
            Text("lifted preview").frame(width: 200, height: 60).background(.green).dropDestination(for: String.self) { _, _ in taken = "by the preview"; return true }
          }
          Text("sack").frame(width: 120, height: 40).background(.gray).onDrag { NSItemProvider(object: "sacked" as NSString) } preview: { Text("sack preview").frame(width: 80, height: 80).background(.red) }
          HStack {
            Text("plain").frame(width: 120, height: 40).background(.gray).draggable("plainly")
            Text("both").frame(width: 100, height: 40).background(.gray).draggable("both").dropDestination(for: String.self) { s, _ in taken = "by both: \(s.joined())"; return true }
          }
          HStack {
            Button("Pop") { isOpen = true }
            Button("spring \(presses)") { presses += 1 }.springLoadingBehavior(.enabled)
            Button("stiff \(stiff)") { stiff += 1 }
          }
          List {
            ForEach(rows, id: \.self) { Text($0) }.dropDestination(for: String.self) { new, at in rows.insert(contentsOf: new, at: at) }
            ForEach(words, id: \.self) { Text($0) }.onInsert(of: [.plainText]) { at, all in
              for p in all { _ = p.loadObject(ofClass: String.self) { s, _ in DispatchQueue.main.async { if let s { words.insert(s, at: at) } } } }
            }
            // A row of the outer one is a view beside more rows
            ForEach(["red", "blue"], id: \.self) { c in
              Text(c)
              ForEach(1..<7) { Text("\(c) \($0)") }
            }.dropDestination(for: String.self) { _, at in taken = "at \(at)" }
          }
        }
      }
      Tab("Bag", systemImage: "bag") { Text("the bag") }
        .dropDestination(for: String.self) { taken = $0.joined(separator: "+") }
      Tab("More", systemImage: "star") { More() }.springLoadingBehavior(.enabled)
      Tab("Coin", systemImage: "circle") { Text("the coin") }
        .draggable("coin")
        .popover(isPresented: $isOpen) { Text("from the tab").padding().presentationCompactAdaptation(.popover) }
    }
  }
}

struct More: View {
  @State private var count = 0
  @State private var isThere = true
  @State private var got = "empty"
  var body: some View {
    VStack(spacing: 16) {
      Text("count \(count)")
      Menu("Menu") {
        Button("Add") { count += 1 }.menuActionDismissBehavior(.disabled)
        Button("Add and close") { count += 10 }
        Menu("Submenu") {
          Button("Hold") { count += 100 }.menuActionDismissBehavior(.disabled)
          Button("Let go") { count += 1000 }
        }
      }
      Button("Toggle") { withAnimation { isThere.toggle() } }
      if isThere { Label("label", systemImage: "star.fill").transition(.symbolEffect) }
      Text(got).frame(width: 200, height: 80).background(.yellow).dropDestination(for: String.self) { s, _ in got = "got \(s.joined())"; return true }
    }
  }
}

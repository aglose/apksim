// What was left out of SwiftUI for a long time: tables with columns, titles that can be changed, rows that are swiped outside of a list, and
// looks that need more than a colour. One page for each group of things, opened by its name in a URL: checkuiremaining://People.
import SwiftUI

@main
struct CheckUIRemainingApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Pages() }.commands { InspectorCommands(); SidebarCommands(); TextEditingCommands(); TextFormattingCommands(); ToolbarCommands() } }
}
struct Pages: View {
  private static let names = ["People", "Tree", "Title", "Loose", "Edges", "Blends", "Layers", "Halves", "Over", "Plates", "Moves", "Minimized", "Named", "Written", "Fitting"]
  @State private var page = "none"
  var body: some View {
    Group {
      switch page {
      case "People": People()
      case "Tree": Tree()
      case "Title": Title()
      case "Loose": Loose()
      case "Edges": Edges()
      case "Blends": Blends()
      case "Layers": Layers()
      case "Halves": Halves(isOver: false)
      case "Over": Halves(isOver: true)
      case "Plates": Plates()
      case "Moves": Moves()
      case "Minimized": Minimized()
      case "Named": Named()
      case "Written": Written()
      case "Fitting": Fitting()
      default: VStack(spacing: 4) { Text("page \(page)"); ForEach(Self.names, id: \.self) { n in Button(n) { page = n } } }
      }
    }
    .onOpenURL { page = $0.host ?? "none" }
  }
}

// Tabs that a user could arrange, and a search field in a toolbar.
import SwiftUI

struct Tabs: View {
  @AppStorage("tabs") private var arranged = TabViewCustomization()
  @State private var chosen = "one"
  @State private var text = ""
  var body: some View {
    TabView(selection: $chosen) {
      Tab("One", systemImage: "1.circle", value: "one") {
        VStack {
          Text("page one, \(arranged[tab: "check.two"].sidebarVisibility == .hidden ? "two hidden" : "two shown")")
          Button("hide two") { arranged[tab: "check.two"].sidebarVisibility = .hidden }
          Button("to closed") { chosen = "closed" }
        }
      }
      .customizationID("check.one").customizationBehavior(.disabled, for: .sidebar)
      TabSection("More") {
        Tab("Two", systemImage: "2.circle", value: "two") { Text("page two") }.customizationID("check.two").defaultVisibility(.hidden, for: .sidebar)
        Tab("Closed", systemImage: "3.circle", value: "closed") { Text("page closed") }.disabled(true)
      }
      Tab(value: "search", role: .search) { NavigationStack { Text("found \(text)").searchable(text: $text) } }
    }
    .tabViewStyle(.sidebarAdaptable).tabViewCustomization($arranged).tabViewSearchActivation(.searchTabSelection)
    .tabViewSidebarHeader { Text("never in a phone") }
  }
}
struct Searching: View {
  let isSmall: Bool
  @State private var text = ""
  var body: some View {
    NavigationStack {
      Text("looking for \(text)").navigationTitle("Kinds")
        .searchable(text: $text, prompt: "find a kind").searchToolbarBehavior(isSmall ? .minimize : .automatic)
        .toolbar {
          ToolbarItem(placement: .bottomBar) { Button("left") {} }
          DefaultToolbarItem(kind: .search, placement: .bottomBar)
        }
    }
  }
}

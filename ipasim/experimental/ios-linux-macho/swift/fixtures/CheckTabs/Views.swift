import SwiftUI

@available(iOS 18, *)
final class Shop: ObservableObject {
  static let shared = Shop()
  @Published var picked = "home"
  @Published var hasThird = true
  @Published var custom = TabViewCustomization()
  private func stands(_ id: String) -> String { if #available(iOS 18.4, *) { "\(custom[tab: id].tabBarVisibility)" } else { "" } }
  func does(_ what: String) {
    switch what {
    case "third": hasThird.toggle()
    case "hidebread": custom[sidebarVisibility: "bread"] = .hidden
    case "reset": custom.resetVisibility(); custom.resetSectionOrder()
    case "custom": print("tabs: custom \(custom[section: "kinds"].tabOrder ?? []) milk \(custom[sidebarVisibility: "milk"]) \(stands("milk"))")
    default: picked = what
    }
  }
}
@available(iOS 18, *)
struct Views: View {
  let isAdaptable: Bool
  @ObservedObject private var shop = Shop.shared
  var body: some View {
    if isAdaptable { Tabs().tabViewStyle(.sidebarAdaptable) } else { Tabs().tabViewStyle(.automatic) }
  }
}
@available(iOS 18, *)
struct At: View {
  let name: String
  @State private var count = 0
  @Environment(\.tabBarPlacement) private var placement
  @Environment(\.isTabBarShowingSections) private var sections
  var body: some View {
    VStack(alignment: .leading) {
      Text("This is \(name)").accessibilityIdentifier("at")
      Text("bar \(placement == .topBar ? "top" : placement == .sidebar ? "side" : placement == .bottomBar ? "bottom" : "none") sections \(sections ? "yes" : "no")")
      Button("Count \(count)") { count += 1 }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
@available(iOS 18, *)
struct Tabs: View {
  @ObservedObject private var shop = Shop.shared
  @State private var said = "nothing"
  @State private var tip = false
  var body: some View {
    TabView(selection: $shop.picked) {
      Tab("Home", systemImage: "house", value: "home") { At(name: "home") }
        .customizationID("home")
        .customizationBehavior(.disabled, for: .sidebar, .tabBar)
      Tab("Inbox", systemImage: "tray", value: "inbox") { NavigationStack { At(name: "inbox").navigationTitle("Letters").toolbar { Button("New") { said = "new" } } } }
        .badge(4)
        .customizationID("inbox")
        .contextMenu { Button("Read all") { said = "read all" } }
        .swipeActions { Button("Mute") { said = "mute" } }
        .popover(isPresented: $tip) { Text("A tip").padding() }
      Tab("Closed", systemImage: "lock", value: "closed") { At(name: "closed") }.disabled(true).customizationID("closed").tabPlacement(.sidebarOnly)
      TabSection("Kinds") {
        Tab("Fruit", systemImage: "leaf", value: "fruit") { At(name: "fruit") }.customizationID("fruit")
        Tab("Bread", systemImage: "cart", value: "bread") { At(name: "bread") }.customizationID("bread")
        Tab("Milk", systemImage: "drop", value: "milk") { At(name: "milk") }.customizationID("milk").defaultVisibility(.hidden, for: .sidebar)
      }
      .customizationID("kinds")
      .sectionActions { Button("Add a kind", systemImage: "plus") { said = "add" } }
      Tab(value: "find", role: .search) { NavigationStack { At(name: "find") } }
    }
    .tabViewCustomization($shop.custom)
    .tabViewSidebarHeader { HStack { Text("Said \(said)"); Button("Tip") { tip = true } } }
    .tabViewSidebarFooter { Text("All rights") }
    .tabViewSidebarBottomBar { Button("Account") { said = "account" } }
    .modifier(Tidy { said = "tidy" })
  }
}
@available(iOS 18, *)
struct Tidy: ViewModifier {
  let action: () -> Void
  init(_ a: @escaping () -> Void) { action = a }
  func body(content: Content) -> some View {
    content.contentToolbar(for: .tabViewSidebar) { Button("Tidy", action: action) }
  }
}
/// Tabs that come and go, and one that says its label in its own body.
@available(iOS 18, *)
struct Some_: View {
  @ObservedObject private var shop = Shop.shared
  @State private var picked = 0
  var body: some View {
    TabView(selection: $picked) {
      At(name: "first").tabItem { Label("First", systemImage: "1.circle") }.tag(0)
      Inner().tag(1)
      if shop.hasThird { At(name: "third").tabItem { Label("Third", systemImage: "3.circle") }.tag(2) }
      At(name: "fourth").tabItem { Label("Fourth", systemImage: "4.circle") }.tag(3)
    }
    .tabViewStyle(.sidebarAdaptable)
  }
}
@available(iOS 18, *)
struct Inner: View {
  var body: some View { At(name: "second").tabItem { Label("Second", systemImage: "2.circle") } }
}

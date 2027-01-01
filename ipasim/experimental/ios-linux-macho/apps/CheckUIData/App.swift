import SwiftData
import SwiftUI

// SwiftUI's data: user defaults, Core Data and SwiftData under views, seen through the interface that Xcode's builds use. The views are
// stacks and buttons only. The models are written out as the macros of Xcode do it, which the open compiler does not have.

@main
struct CheckUIDataApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }                                  // check.py reads what is printed
  var body: some Scene {
    WindowGroup { Pages() }
      .modelContainer(for: [Note.self]) { if case .success(let c) = $0 { print("container made, autosave \(MainActor.assumeIsolated { c.mainContext.autosaveEnabled })") } }
      .environment(\.greeting, "from the scene")
      .defaultAppStorage(UserDefaults(suiteName: "scene.defaults")!)
  }
}
private struct GreetingKey: EnvironmentKey { static let defaultValue = "none" }
extension EnvironmentValues { var greeting: String { get { self[GreetingKey.self] } set { self[GreetingKey.self] = newValue } } }

struct Pages: View {
  @SceneStorage("page") private var page = "Defaults"
  @Environment(\.greeting) private var greeting
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 10) { ForEach(["Defaults", "Scene", "Fetch", "Sections", "Models", "Observed"], id: \.self) { p in Button(p) { page = p }.font(.footnote) } }
      Text("greeting \(greeting)").font(.footnote)
      switch page {
      case "Fetch": FetchPage()
      case "Sections": SectionsPage().environment(\.managedObjectContext, Store.shared.viewContext)
      case "Models": ModelsPage()
      case "Observed": ObservedPage()
      case "Scene": ScenePage()
      default: DefaultsPage().defaultAppStorage(.standard)
      }
      Spacer()
    }
  }
}

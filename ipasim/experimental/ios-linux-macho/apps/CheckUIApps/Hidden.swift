import SwiftUI

/// What a tab that is hidden has is kept while its TabView is there, and goes with it.
struct Hidden: View {
  let isPaged: Bool
  @State private var isThere = true
  @State private var isHidden = false
  @State private var kept = "?"
  var body: some View {
    VStack {
      Text("kept \(kept)")
      Button(isHidden ? "Show" : "Hide") { isHidden.toggle() }
      Button("Away") { isThere = false }
      Button("Count") { kept = "\(Held.count)" }
      if isThere {
        if isPaged { tabs.tabViewStyle(.page) } else { tabs }
      }
    }
  }
  private var tabs: some View {
    TabView {
      Tab("First", systemImage: "1.circle") { Holder(name: "first") }.hidden(isHidden)
      Tab("Second", systemImage: "2.circle") { Text("second") }
    }
  }
}
final class Held: ObservableObject {
  @MainActor static var count = 0
  @MainActor init() { Held.count += 1 }
  deinit { MainActor.assumeIsolated { Held.count -= 1 } }
}
struct Holder: View {
  let name: String
  @StateObject private var held = Held()   // made once, not with each value of the view
  var body: some View { Text(name) }
}

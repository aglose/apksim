// Birds: tips with a file of their own, one new tip a day, and what a launch leaves for the next.
import SwiftUI
import TipKit

// Nobody else needs to know of it.
private struct SongTip: Tip {
  static let heard = Tips.Parameter(SongTip.self, "heard", 0)
  var title: Text { Text("Songs") }
}
struct NestTip: Tip { var title: Text { Text("Where they nest") } }
struct EggTip: Tip { var title: Text { Text("What the eggs look like") } }
struct FeederTip: Tip {
  var title: Text { Text("Keep the feeder full") }
  var options: [any TipOption] {
    IgnoresDisplayFrequency(true)
    MaxDisplayDuration(600)
  }
}

@main struct Birds: App {
  init() {
    let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Tips")
    if UserDefaults.standard.bool(forKey: "reset") {
      try? Tips.resetDatastore()
      UserDefaults.standard.set(false, forKey: "reset")
    }
    try? Tips.configure([.datastoreLocation(.url(folder)), .displayFrequency(.daily)])
  }
  var body: some Scene {
    WindowGroup {
      TabView {
        List {
          Garden()
          TipView(NestTip())
          TipView(EggTip())
        }
        .tabItem { Label("Garden", systemImage: "leaf") }
        TipView(FeederTip()).tabItem { Label("Feeder", systemImage: "house") }
      }
    }
  }
}

struct Garden: View {
  @State private var heard = SongTip.heard.wrappedValue
  var body: some View {
    Text("Heard \(heard)")
    Button("Listen") {
      SongTip.heard.wrappedValue += 1
      heard = SongTip.heard.wrappedValue
    }
    Button("Forget next time") { UserDefaults.standard.set(true, forKey: "reset") }
  }
}

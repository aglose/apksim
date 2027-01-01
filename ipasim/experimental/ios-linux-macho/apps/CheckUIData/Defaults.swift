import Combine
import SwiftUI

enum Size: String { case small, large }
enum Level: Int { case low = 1, high = 2 }

struct DefaultsPage: View {
  @AppStorage("flag") private var flag = false
  @AppStorage("count") private var count = 3
  @AppStorage("ratio") private var ratio = 0.5
  @AppStorage("name") private var name = "nobody"
  @AppStorage("maybe") private var maybe: String?
  @AppStorage("maybeCount") private var maybeCount: Int?
  @AppStorage("size") private var size = Size.small
  @AppStorage("level") private var level: Level?
  @AppStorage("page") private var page = URL(string: "https://example.org/a")!
  @AppStorage("data") private var data = Data([1, 2])
  @AppStorage("mine", store: UserDefaults(suiteName: "own")) private var mine = 0
  var body: some View {
    VStack(spacing: 6) {
      Text("flag \(String(flag)), count \(count), ratio \(ratio, specifier: "%.2f"), name \(name)")
      Text("maybe \(maybe ?? "nil"), \(maybeCount.map(String.init) ?? "nil"), size \(size.rawValue), level \(level.map { String($0.rawValue) } ?? "nil")")
      Text("page \(page.lastPathComponent), data \(data.count), mine \(mine)")
      Button("write") {
        flag = true; count += 1; ratio = 0.75; name = "somebody"; maybe = "this"; maybeCount = 7; size = .large; level = .high
        page = URL(string: "https://example.org/b")!; data = Data([1, 2, 3]); mine = 9
      }
      Button("take back") { maybe = nil; maybeCount = nil; level = nil }
      Button("elsewhere") { UserDefaults.standard.set(40, forKey: "count"); UserDefaults(suiteName: "own")!.set(41, forKey: "mine") }
      Button("another thread") { Thread.detachNewThread { UserDefaults.standard.set("thread", forKey: "name") } }
      Button("wrong value") { UserDefaults.standard.set("enormous", forKey: "size"); UserDefaults.standard.removeObject(forKey: "count") }
      Child(count: $count)
      Row(key: "row one"); Row(key: "row two")
    }
  }
}
struct Child: View {
  @Binding var count: Int
  var body: some View { Button("child \(count)") { count += 10 } }
}
/// The key is given by the parent.
struct Row: View {
  @AppStorage private var n: Int
  private let key: String
  init(key: String) { self.key = key; _n = AppStorage(wrappedValue: 0, key) }
  var body: some View { Button("\(key): \(n)") { n += 1 } }
}

struct ScenePage: View {
  @AppStorage("ofScene") private var n = 0
  @SceneStorage("draft") private var draft: String?
  @SceneStorage("tab") private var tab = Level.low
  var body: some View {
    VStack(spacing: 6) {
      Text("n \(n), in the suite \(UserDefaults(suiteName: "scene.defaults")!.integer(forKey: "ofScene")), not standard \(UserDefaults.standard.integer(forKey: "ofScene"))")
      Text("draft \(draft ?? "nil"), tab \(tab.rawValue)")
      Button("n + 1") { n += 1 }
      Button("draft") { draft = (draft ?? "") + "x"; tab = .high }
    }
  }
}

/// @AppStorage in an object, as settings are often kept.
final class Settings: ObservableObject {
  @AppStorage("volume") var volume = 5
  @Published var other = 0
}
struct ObservedPage: View {
  @StateObject private var settings = Settings()
  @AppStorage("volume", store: .standard) private var same = 5
  @State private var bodies = 0
  var body: some View {
    VStack(spacing: 6) {
      Text("volume \(settings.volume) and \(same)")
      Button("louder") { settings.volume += 1 }
      Button("quiet") { UserDefaults.standard.set(0, forKey: "volume") }
      VolumeRow(volume: $settings.volume)
    }
  }
}
struct VolumeRow: View {
  @Binding var volume: Int
  var body: some View { Button("row \(volume)") { volume *= 2 } }
}

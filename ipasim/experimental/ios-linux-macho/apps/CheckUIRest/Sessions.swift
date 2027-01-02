// What iOS 26 tells of drags, work in the background, and a scene that UIKit's delegate brings.
import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: Drags

struct Fruit: Codable, Identifiable, Transferable {
  var id: String
  static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}
struct DragsPage: View {
  @State private var fruits = ["apple", "pear", "plum", "fig"].map { Fruit(id: $0) }
  @State private var drag = "no drag"
  @State private var drop = "no drop"
  @State private var basket = ["basket"]
  @State private var seen: [String] = []
  /// Each phase once in a row, and what is dragged.
  private func heard(_ s: DragSession) {
    if s.phase == .initial { seen = [] }
    if seen.last != "\(s.phase)" { seen.append("\(s.phase)") }
    drag = "\(seen.joined(separator: " ")): \(s.draggedItemIDs(for: String.self).joined(separator: "+"))"
    if s.phase == .ended(.move) { let gone = s.draggedItemIDs(for: String.self); fruits.removeAll { gone.contains($0.id) } }
  }
  var body: some View {
    VStack(spacing: 14) {
      Text(drag)
      Text(drop)
      Text(basket.joined(separator: " "))
      VStack(spacing: 4) {
        ForEach(fruits) { f in Text(f.id).frame(width: 240, height: 44).contentShape(Rectangle()).draggable(containerItemID: f.id) }
      }
      .dragContainer(for: Fruit.self) { ids in fruits.filter { ids.contains($0.id) } }
      .dragContainerSelection(["plum", "apple"])
      .dragConfiguration(DragConfiguration(allowMove: true))
      .onDragSessionUpdated(heard)
      Text("crate").frame(width: 240, height: 44).contentShape(Rectangle()).draggable(Fruit(id: "crate")).onDragSessionUpdated(heard)
      Text("drop here").frame(width: 300, height: 100).contentShape(Rectangle())
        .dropDestination(for: Fruit.self) { all, s in basket += all.map(\.id) }
        .dropConfiguration { s in DropConfiguration(operation: s.suggestedOperations.contains(.move) ? .move : .copy) }
        .onDropSessionUpdated { s in drop = "\(s.phase) \(s.itemsCount) \(s.suggestedOperations) in \(Int(s.size.width))x\(Int(s.size.height)) \(CGRect(origin: .zero, size: s.size).contains(s.location))" }
      Text("no fruit").frame(width: 300, height: 60).contentShape(Rectangle())
        .dropDestination(for: Fruit.self, isEnabled: false) { _, _ in basket.append("never") }
    }
  }
}

// MARK: Work in the background

@MainActor final class Works: ObservableObject {
  static let shared = Works()
  @Published var said: [String] = ["did"]
  func add(_ s: String) { said.append(s) }
}
extension Scene {
  /// What the app does in the background.
  nonisolated func works() -> some Scene {
    backgroundTask(.appRefresh("news")) { await Works.shared.add("news") }
      .backgroundTask(.urlSession(matching: { $0.hasPrefix("b") })) { name in await Works.shared.add("session \(name)") }
      .backgroundTask(.processingTask("long")) {
        do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { await Works.shared.add("cancelled") }
      }
  }
}
/// The runner's hook, by its name: what the control command `background` calls.
func wake(_ words: String) -> String {
  guard let hook = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "apx_command_background") else { return "no hook" }
  let run = unsafeBitCast(hook, to: (@convention(c) (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?).self)
  guard let said = run(words) else { return "nothing" }
  defer { free(said) }
  return String(cString: said)
}
struct WorkPage: View {
  @ObservedObject private var works = Works.shared
  @State private var answer = "no answer"
  /// As the system does when the transfers of a background session are through.
  private func session(_ name: String) {
    let app = UIApplication.shared
    app.delegate?.application?(app, handleEventsForBackgroundURLSession: name, completionHandler: { MainActor.assumeIsolated { Works.shared.add("completed \(name)") } })
  }
  var body: some View {
    VStack(spacing: 16) {
      Text(works.said.joined(separator: ", "))
      Text(answer)
      Button("Refresh") { answer = wake("refresh news") }
      Button("Unknown") { answer = wake("refresh weather") }
      Button("Long") { answer = wake("processing long 0.3") }
      Button("Result") { answer = "result \(wake("result"))" }
      Button("Session b1") { session("b1") }
      Button("Session c1") { session("c1") }
      Button("Be hosted") { UserDefaults.standard.set("hosted", forKey: "documents"); answer = "hosted next" }
    }
  }
}

// MARK: A scene that its delegate brings

struct Hosted: App {
  @UIApplicationDelegateAdaptor(HostedAppDelegate.self) private var delegate
  var body: some Scene { WindowGroup { Text("the app's own window") } }
}
final class HostedAppDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let c = UISceneConfiguration(name: nil, sessionRole: session.role)
    c.delegateClass = HostedDelegate.self
    return c
  }
}
final class HostedDelegate: NSObject, UIHostingSceneDelegate, ObservableObject {
  @Published var calls: [String] = ["delegate"]
  static var rootScene: some Scene {
    WindowGroup(id: "hosted") { HostedPage() }
    WindowGroup(id: "number", for: Int.self) { n in Text("number \(n.wrappedValue ?? 0)") }
  }
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) { calls.append("connected") }
  func sceneDidBecomeActive(_ scene: UIScene) { calls.append("active") }
}
struct HostedPage: View {
  @EnvironmentObject private var delegate: HostedDelegate
  @Environment(\.scenePhase) private var phase
  @State private var said = "not asked"
  private func ask() {
    typealias R = UISceneSessionActivationRequest
    let all: [R?] = [R(hostingDelegateClass: HostedDelegate.self), R(hostingDelegateClass: HostedDelegate.self, id: "hosted"), R(hostingDelegateClass: HostedDelegate.self, id: "nowhere"),
                     R(hostingDelegateClass: HostedDelegate.self, value: 5), R(hostingDelegateClass: HostedDelegate.self, value: "five"),
                     R(hostingDelegateClass: HostedDelegate.self, id: "number", value: 5), R(hostingDelegateClass: HostedDelegate.self, id: "hosted", value: 5)]
    said = all.map { $0 == nil ? "no" : "yes" }.joined(separator: " ")
  }
  var body: some View {
    VStack(spacing: 20) {
      Text("a hosted scene")
      Text(phase == .active ? "phase active" : "phase \(phase)")
      Text(delegate.calls.joined(separator: " "))
      Text(said)
      Button("Ask") { ask() }
      Button("Be pages") { UserDefaults.standard.removeObject(forKey: "documents"); said = "pages next" }
    }
  }
}

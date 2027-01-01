// What went wrong between two things that work alone: a delegate and a view, a sheet and the row that it belongs to, a drawing and what it reads.
import Observation
import SwiftUI
import UIKit

// A page for each, opened by its name in a URL: checkuibetween://Chores.
@main
struct CheckUIBetweenApp: App {
  @UIApplicationDelegateAdaptor(Delegate.self) var delegate
  init() { setvbuf(stdout, nil, _IOLBF, 0) }  // check.py reads what is printed
  var body: some Scene { WindowGroup { [token = delegate.token] in Pages(token: token) } }
}
struct Pages: View {
  let token: Int
  @State private var page = "none"
  var body: some View {
    Group {
      switch page {
      case "Delegates": Delegates(token: token)
      case "Chores": Chores()
      case "Drawings": Drawings()
      case "Numbers": Numbers()
      case "Barred": Barred()
      case "RowSheet": RowSheet()
      case "Shared": Shared()
      case "Kept": Kept()
      case "Swiped": Swiped()
      case "Heads": Heads()
      case "Converted": Converted()
      case "Growing": Growing()
      case "none": Text("page none")
      default: AsPublished(name: page)
      }
    }
    .onOpenURL { page = $0.host ?? "none" }
  }
}

// MARK: Delegates, which are in the environment when they are observable. The scene's is no UIResponder

final class Delegate: NSObject, UIApplicationDelegate, ObservableObject {
  @Published var token = 0
  func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let c = UISceneConfiguration(name: nil, sessionRole: s.role)
    c.delegateClass = SceneDelegate.self; return c
  }
}
@Observable final class SceneDelegate: NSObject, UIWindowSceneDelegate {
  var state = "new"
  func sceneDidBecomeActive(_ scene: UIScene) { state = "active" }
}
struct Delegates: View {
  let token: Int
  @EnvironmentObject private var delegate: Delegate
  @Environment(SceneDelegate.self) private var scene
  var body: some View {
    VStack(spacing: 12) {
      Text("app \(token) view \(delegate.token) scene \(scene.state)")
      Button("Token") { delegate.token += 1 }
      Button("Scene") { scene.state = "touched" }
    }
  }
}

// MARK: An app's `==` that leaves something out

struct Chore: Identifiable, Equatable {
  let id: Int
  var name: String, done = false
  static func == (a: Chore, b: Chore) -> Bool { a.id == b.id }
}
struct ChoreLabel: UIViewRepresentable {
  let chore: Chore
  func makeUIView(context: Context) -> UILabel { UILabel() }
  func updateUIView(_ v: UILabel, context: Context) { v.text = "kit \(chore.name) \(chore.done)" }
}
struct Chores: View {
  @State private var chores = [Chore(id: 1, name: "wash")]
  var body: some View {
    VStack(spacing: 12) {
      Text("own \(chores[0].name) \(chores[0].done ? "true" : "false")")
      ChoreLabel(chore: chores[0]).fixedSize()
      Button("Finish") { chores[0].done.toggle() }
      Button("Name it") { chores[0].name = "dry" }
    }
  }
}

// MARK: Drawings that read an object, which nothing else on the page does

@Observable final class Level { var part = 0.5 }
struct Part: Shape { let level: Level; func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX, y: r.minY, width: r.width * level.part, height: r.height)) } }
struct Ring: Shape { func path(in r: CGRect) -> Path { Path { $0.addRect(r); $0.addRect(r.insetBy(dx: 20, dy: 10)) } } }
struct Slid: GeometryEffect { let level: Level; func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 40 * (level.part - 0.5), y: 0)) } }
struct Drawings: View {
  @State private var level = Level()
  @State private var hollow = false
  func row(_ name: String, _ v: some View) -> some View { HStack(spacing: 0) { Text(name).frame(width: 110, alignment: .leading); v.frame(width: 80, height: 40) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button("Fill up") { level.part = 1 }
      Button("Hollow") { hollow.toggle() }
      row("canvas", Canvas { c, z in c.fill(Path(CGRect(x: 0, y: 0, width: z.width * level.part, height: z.height)), with: .color(.red)) })
      row("shape", Part(level: level).fill(.red))
      row("clip", Color.red.clipShape(Part(level: level)))
      row("slid", Color.red.frame(width: 40, height: 40).modifier(Slid(level: level)).frame(width: 80, alignment: .leading))
      row("visual", Color.red.frame(width: 40, height: 40).visualEffect { [level] v, _ in v.offset(x: 40 * (level.part - 0.5) * 2) }.frame(width: 80, alignment: .leading))
      row("ring", Ring().fill(.red, style: FillStyle(eoFill: hollow)))
    }
  }
}

// MARK: Fields

struct Numbers: View {
  @State private var n = 1
  @State private var saved = "none"
  static let formatter = NumberFormatter()
  var body: some View {
    VStack(spacing: 12) {
      TextField("Number", value: $n, formatter: Self.formatter, onCommit: { saved = "commit \(n)" }).onSubmit { saved += " submit \(n)" }.textFieldStyle(.roundedBorder)
      Text("n \(n) saved \(saved)")
    }
  }
}
/// A field of UIKit's with a bar of its own over the keyboard, on a page that has something in its bar.
struct Barred: View {
  struct Field: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextField {
      let f = UITextField(), b = UILabel()
      f.placeholder = "Kit field"; b.text = "Formats"; b.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
      f.inputAccessoryView = b; return f
    }
    func updateUIView(_ f: UITextField, context: Context) {}
  }
  @State private var text = ""
  @State private var hasOwn = false
  var body: some View {
    NavigationStack {
      VStack(spacing: 12) {
        Field().frame(width: 200, height: 40)
        TextField("Our field", text: $text)
        Button("With keys") { hasOwn = true }
      }
      .toolbar { ToolbarItem(placement: .primaryAction) { Button("Bar item") {} }; if hasOwn { ToolbarItem(placement: .keyboard) { Text("Ours") } } }
    }
  }
}

// MARK: Pages that come and go

struct RowSheet: View {
  @State private var rows = ["one", "two"]
  @State private var isAsked = false
  struct Row: View {
    let name: String, delete: () -> Void
    @State private var isOpen = false
    var body: some View { Button("Open \(name)") { isOpen = true }.sheet(isPresented: $isOpen) { Button("Delete \(name)", action: delete) } }
  }
  var body: some View {
    VStack { ForEach(rows, id: \.self) { r in Row(name: r) { rows.removeAll { $0 == r }; isAsked = true } } }
      .alert("Deleted", isPresented: $isAsked) { Button("Good") {} }
  }
}
struct Shared: View {
  @State private var isAsked = false
  var body: some View {
    ShareLink("Share it", item: "shared words").simultaneousGesture(TapGesture().onEnded { Task { try? await Task.sleep(for: .seconds(1)); isAsked = true } })
      .alert("While it was shared", isPresented: $isAsked) { Button("Good") {} }
  }
}
struct Kept: View {
  final class Thing: ObservableObject { let name = "thing"; deinit { print("a thing ended") } }
  struct Low: View { let thing: Thing; var body: some View { Text("low \(thing.name)") } }
  struct Inside: View {
    @StateObject private var thing = Thing()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
      Button("Close") { dismiss() }.toolbar {
        ToolbarItem(placement: .bottomBar) { Low(thing: thing) }
        ToolbarItem(placement: .keyboard) { Low(thing: thing) }
      }
    }
  }
  @State private var isOpen = false
  var body: some View { Button("Open") { isOpen = true }.sheet(isPresented: $isOpen) { NavigationStack { Inside() } } }
}
struct Swiped: View {
  var body: some View {
    NavigationStack {
      NavigationLink("Further") { Text("the detail").navigationTitle("Detail") }.navigationTitle("First").onAppear { print("first appears") }.onDisappear { print("first goes") }
    }
  }
}

// MARK: Lists and gestures

struct Heads: View {
  @State private var n = 0
  var body: some View {
    List {
      Section { Text("a row") } header: { Text("Head one") }
      Section { ForEach(0 ..< n, id: \.self) { Text("new \($0)") } } header: { Text("Head two") }.listRowSeparator(.hidden)
      Section { Button("Again \(n)") { n = n == 0 ? 1 : 0 } }
    }
  }
}
struct Converted: View {
  @State private var said = "none"
  struct Tap: UIGestureRecognizerRepresentable {
    let say: (String) -> Void
    final class Coordinator: NSObject {
      let converter: CoordinateSpaceConverter
      init(_ c: CoordinateSpaceConverter) { converter = c }
      func at() -> String { let p = converter.localLocation; return "\(Int(p.x.rounded())) \(Int(p.y.rounded()))" }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter) }
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }
    func handleUIGestureRecognizerAction(_ g: UITapGestureRecognizer, context: Context) { say(context.coordinator.at()) }
  }
  var body: some View { VStack { Text("tapped at \(said)"); Text("target").frame(width: 200, height: 100).background(Color.yellow).gesture(Tap { said = $0 }) } }
}

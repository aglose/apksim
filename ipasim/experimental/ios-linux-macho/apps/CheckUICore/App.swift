import Combine
import SwiftUI
import UIKit

// What an app declares itself, seen by SwiftUI's kernel through nothing but the app's own conformances: views, modifiers, keys, layouts,
// button styles, UIKit in SwiftUI and SwiftUI in UIKit, objects, tasks and an app delegate. check.py drives it.

@main
struct CheckUICoreApp: App {
  @UIApplicationDelegateAdaptor(Delegate.self) var delegate
  @StateObject private var session = Session()
  @State private var opened = 0
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      Root(delegate: delegate.launched, opened: opened, phase: phase)
        .environmentObject(session)
        .onOpenURL { opened += $0.lastPathComponent == "two" ? 2 : 1 }
    }
    .onChange(of: opened) { print("app opened \($0)") }
  }
}
final class Delegate: NSObject, UIApplicationDelegate {
  var launched = "not launched"
  override init() { setvbuf(stdout, nil, _IOLBF, 0) }  // check.py reads what is printed
  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    launched = "launched"
    return true
  }
}
final class Session: ObservableObject { @Published var name = "nobody" }
final class Clock: ObservableObject {
  @Published var ticks = 0
  let number: Int
  static var made = 0
  init() { Clock.made += 1; number = Clock.made }
  /// From another thread, as downloads do it: the kernel brings it to the main one.
  /// Tells of a change, and makes it long after the main thread could have looked.
  private(set) var late = 0
  func change() { let me = self; Thread.detachNewThread { me.objectWillChange.send(); Thread.sleep(forTimeInterval: 0.1); me.late += 1 } }
  func tick() { let me = self; Thread.detachNewThread { me.ticks += 1 } }
}

struct AccentKey: EnvironmentKey { static let defaultValue = "plain" }
extension EnvironmentValues { var accent: String { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }
struct WidestKey: PreferenceKey {
  static let defaultValue: Int = 0
  static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

struct Root: View {
  let delegate: String, opened: Int, phase: ScenePhase
  @State private var page = "State"
  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 10) {
        ForEach(["State", "Objects", "UIKit", "Layout"], id: \.self) { p in Button(p) { page = p } }
      }
      Text("\(delegate), \(phase == .active ? "active" : "not active"), opened \(opened)").font(.footnote)
      switch page {
      case "State": StatePage()
      case "Objects": ObjectsPage()
      case "UIKit": UIKitPage()
      default: LayoutPage()
      }
    }
    .padding(8)
  }
}

// MARK: State, identity, modifiers, environment, preferences, actions

struct Row: View {
  let name: String
  @State private var taps = 0
  @Environment(\.accent) private var accent
  var body: some View { Button("\(name) \(taps) \(accent)") { taps += 1 } }
}
struct Framed: ViewModifier {
  @State private var seen = 0
  func body(content: Content) -> some View { VStack(spacing: 2) { Button("seen \(seen)") { seen += 1 }; content } }
}
/// A property of the app's own that is made of SwiftUI's, and counts how often it is brought up to date.
@propertyWrapper struct Doubled: DynamicProperty {
  @State private var value = 1
  private var updates = 0
  var wrappedValue: Int { get { value * 2 } nonmutating set { value = newValue / 2 } }
  mutating func update() { updates = 1 }
  var ready: Bool { updates == 1 }
}
struct StatePage: View {
  @State private var n = 0
  @State private var names = ["a", "b", "c"]
  @State private var log = "log"
  @State private var widest = 0
  @State private var id = 1
  @Doubled private var doubled
  var body: some View {
    VStack(spacing: 6) {
      Text("n \(n)")
      Button("plus") { n += 1 }
      if n % 2 == 0 { Row(name: "even") } else { Row(name: "odd") }
      ForEach(names, id: \.self) { Row(name: $0).preference(key: WidestKey.self, value: names.count * 10) }
      Button("shuffle") { names.reverse(); names.removeAll { $0 == "b" } }
      Text("framed").modifier(Framed())
      Button("doubled \(doubled) \(_doubled.ready ? "updated" : "stale")") { doubled *= 4 }
      Row(name: "id").id(id)
      Button("new id") { id += 1 }
      Text("widest \(widest)")
      Text(log)
    }
    .environment(\.accent, n > 1 ? "red" : "blue")
    .onChange(of: n) { log = "changed to \($0)" }
    .onAppear { log = "appeared" }
    .onPreferenceChange(WidestKey.self) { widest = $0 }
  }
}

// MARK: Objects and tasks

struct ObjectsPage: View {
  @StateObject private var clock = Clock()
  @EnvironmentObject private var session: Session
  @State private var turn = 0
  @State private var loaded = "loading"
  @State private var shown = true
  var body: some View {
    VStack(spacing: 6) {
      Text("clock \(clock.number) ticks \(clock.ticks)")
      Button("tick") { clock.tick() }
      Button("late \(clock.late)") { clock.change() }
      Button("turn \(turn)") { turn += 1 }
      Watch(clock: clock)
      Button("name: \(session.name)") { session.name = "somebody" }
      Text(loaded)
      if shown { Waiting(done: $loaded) }
      Button("hide") { shown = false }
    }
    .task(id: turn) {
      try? await Task.sleep(nanoseconds: 50_000_000)
      loaded = "loaded \(turn)"
    }
  }
}
struct Watch: View {
  @ObservedObject var clock: Clock
  var body: some View { Button("watched \(clock.ticks)") { $clock.ticks.wrappedValue += 10 } }
}
struct Waiting: View {
  @Binding var done: String
  var body: some View {
    Text("waiting").task {
      do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { done = "cancelled" }
    }
  }
}

// MARK: UIKit in SwiftUI and SwiftUI in UIKit

struct Old: UIViewRepresentable {
  var n: Int
  @Environment(\.accent) var accent
  final class Coordinator: NSObject {
    var updates = 0, tapped: () -> Void = {}
    @objc func fire() { tapped() }
  }
  @Binding var pressed: Int
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> UIButton {
    let b = UIButton(type: .system)
    b.addTarget(context.coordinator, action: #selector(Coordinator.fire), for: .touchUpInside)
    return b
  }
  func updateUIView(_ b: UIButton, context: Context) {
    context.coordinator.updates += 1
    context.coordinator.tapped = { pressed += 1 }
    b.setTitle("UIKit \(n) \(context.environment.accent), update \(context.coordinator.updates)", for: .normal)
  }
  static func dismantleUIView(_ b: UIButton, coordinator: Coordinator) { print("dismantled after \(coordinator.updates)") }
}
struct Bar: UIViewRepresentable {      // no coordinator, and a size of its own making
  func makeUIView(context: Context) -> UIView { let v = UIView(); v.backgroundColor = .systemRed; v.accessibilityIdentifier = "bar"; return v }
  func updateUIView(_ v: UIView, context: Context) {}
  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { CGSize(width: (proposal.width ?? 100) / 2, height: 6) }
}
/// A navigation controller of the app's whose pages are SwiftUI.
struct Pages: UIViewControllerRepresentable {
  let n: Int
  func makeUIViewController(context: Context) -> UINavigationController { UINavigationController(rootViewController: Page(n: n)) }
  func updateUIViewController(_ c: UINavigationController, context: Context) { (c.viewControllers.first as? Page)?.rootView = PageContent(n: n, next: nil) }
}
final class Page: UIHostingController<PageContent> {
  let more = "a field that SwiftUI does not know"
  init(n: Int) {
    super.init(rootView: PageContent(n: n, next: nil))
    title = "page of \(more.count)"
  }
  required init?(coder: NSCoder) { super.init(coder: coder, rootView: PageContent(n: 0, next: nil)) }
  override func viewDidLoad() {
    super.viewDidLoad()
    rootView.next = { [weak self] in self?.navigationController?.pushViewController(Page(n: 100), animated: true) }
  }
  override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); print("page appeared in \(parent.map { "\(type(of: $0))" } ?? "nothing")") }
}
struct PageContent: View {
  var n: Int, next: (() -> Void)?
  @State private var kept = 0
  var body: some View {
    VStack(spacing: 6) {
      Text("page \(n)")
      Button("kept \(kept)") { kept += 1 }
      Button("push") { next?() }
    }
  }
}
struct UIKitPage: View {
  @State private var n = 0
  @State private var pressed = 0
  @State private var shown = true
  var body: some View {
    VStack(spacing: 6) {
      Button("count \(n)") { n += 1 }
      Text("pressed \(pressed)")
      if shown { Old(n: n, pressed: $pressed) }
      Button("drop") { shown = false }
      Bar()
      Pages(n: n).frame(height: 300)
    }
    .environment(\.accent, "green")
  }
}

// MARK: Layouts and styles

struct Diagonal: Layout {
  var step: CGFloat
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let s = subviews.map { $0.sizeThatFits(.unspecified) }
    return CGSize(width: (s.map(\.width).max() ?? 0) + step * CGFloat(s.count - 1), height: s.reduce(0) { $0 + $1.height })
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var p = bounds.origin
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      s.place(at: p, anchor: .topLeading, proposal: ProposedViewSize(size))
      p.x += step; p.y += size.height
    }
  }
}
struct Loud: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 4) { configuration.label; Text(!isEnabled ? "off" : configuration.isPressed ? "down" : "up") }
      .padding(6)
  }
}
struct LayoutPage: View {
  @State private var step: CGFloat = 20
  @State private var off = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Diagonal(step: step) { Text("first"); Text("second"); Text("third") }
      Button("wider") { withAnimation(.linear(duration: 0.2)) { step = 60 } }
      Button("loud") { off = true }.buttonStyle(Loud()).disabled(off)
      HStack(spacing: 0) { Text("left"); Spacer(); Text("right") }.frame(width: 300)
      ZStack(alignment: .bottomTrailing) { Color.blue; Text("corner").foregroundColor(.white) }.frame(width: 120, height: 60)
    }
  }
}

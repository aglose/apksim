// What a reader of the screen does with an app: the order of the elements, the one that has the cursor, where it taps, scrolls and zooms, and
// the app that puts the cursor somewhere. The runner's command `voiceover` is the reader.
import SwiftUI
import UIKit

@main struct Reading: App {
  var body: some Scene {
    WindowGroup {
      TabView {
        Tab("Order", systemImage: "list.number") { OrderPage() }
        Tab("Focus", systemImage: "scope") { FocusPage() }
        Tab("Acts", systemImage: "hand.tap") { ActsPage() }
        Tab("Kit", systemImage: "square") { Kit().ignoresSafeArea() }
        Tab("Turns", systemImage: "arrow.triangle.2.circlepath") { TurnsPage() }
      }
    }
  }
}

struct OrderPage: View {
  @Namespace private var names
  var body: some View {
    VStack(spacing: 12) {
      Text("plain one")
      Text("last").accessibilitySortPriority(-1)
      Text("first").accessibilitySortPriority(2)
      // In order among themselves, and together where the stack stands
      HStack { Text("inner b"); Text("inner a").accessibilitySortPriority(5) }.accessibilityElement(children: .contain).accessibilitySortPriority(1)
      HStack { Text("one"); Text("two") }.accessibilityElement(children: .combine)
      Text("nobody hears").accessibilityHidden(true)
      HStack {
        Text("Volume").accessibilityLabeledPair(role: .label, id: "v", in: names)
        Text("11").accessibilityLabeledPair(role: .content, id: "v", in: names)
      }
      Button("plain two") {}
    }
  }
}

enum Field: Hashable { case name, city }
struct FocusPage: View {
  @AccessibilityFocusState private var field: Field?
  @AccessibilityFocusState private var isAlarmed: Bool
  @AccessibilityFocusState(for: .switchControl) private var isSwitched: Bool
  @State private var alarm = false
  @State private var second = false
  var body: some View {
    VStack(spacing: 12) {
      Text("on \(field.map { "\($0)" } ?? "nothing"), alarm \(isAlarmed ? "yes" : "no"), switch \(isSwitched ? "yes" : "no")")
      if alarm { Text("fire").accessibilityFocused($isAlarmed) }
      Text("name").accessibilityFocused($field, equals: .name).accessibilityFocused($isSwitched)
      // The label makes an element around the view that has the state
      Text("x").accessibilityFocused($field, equals: .city).accessibilityLabel("city")
      Button("To city") { field = .city }
      Button("Alarm") { alarm = true; isAlarmed = true }
      Button("Calm") { alarm = false }
      Button("Second") { second = true }
    }
    .sheet(isPresented: $second) { SecondPage() }
  }
}
struct SecondPage: View {
  @AccessibilityFocusState private var isThere: Bool
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(spacing: 12) {
      Text("in the sheet")
      Text("default place").accessibilityFocused($isThere)
      Text(isThere ? "there" : "not there")
      Button("Close") { dismiss() }
    }
    .accessibilityDefaultFocus($isThere, true)
  }
}

struct ActsPage: View {
  @State private var said = "nothing"
  @State private var scale = 1.0
  @State private var level = 5
  @State private var taps = 0
  private func name(_ e: Edge) -> String { switch e { case .top: "top"; case .bottom: "bottom"; case .leading: "leading"; case .trailing: "trailing" } }
  var body: some View {
    VStack(spacing: 12) {
      Text(said)
      Text("map").frame(width: 200, height: 100).contentShape(Rectangle())
        .accessibilityZoomAction { a in
          scale += a.direction == .zoomIn ? 0.5 : -0.5
          said = "scale \(scale) at \(a.location.x),\(a.location.y) \(Int(a.point.x)),\(Int(a.point.y))"
        }
        .accessibilityActivationPoint(UnitPoint(x: 0.25, y: 0.5))
      // A tap in the right half counts, and the reader is told to tap there
      HStack(spacing: 0) { Color.gray; Color.green.onTapGesture { taps += 1; said = "right \(taps)" } }.frame(width: 200, height: 40)
        .accessibilityElement().accessibilityLabel("halves").accessibilityActivationPoint(CGPoint(x: 150, y: 20))
      Text("level \(level)").accessibilityLabel("level").accessibilityAdjustableAction { d in level += d == .increment ? 1 : -1; said = "level is \(level)" }
        .accessibilityAction(named: "Reset") { level = 5; said = "reset" }.accessibilityAction(.escape) { said = "escaped" }
      Text("let n = 1").accessibilityTextContentType(.sourceCode).accessibilityIdentifier("code")
      Button("Press") { said = "pressed" }
      ScrollView { VStack(spacing: 0) { ForEach(0..<12) { Text("row \($0)").frame(height: 60) } } }.frame(height: 180)
        .accessibilityScrollAction { said = "edge \(name($0))" }
    }
  }
}

/// The cursor stays where it is, and what the view under it stands for changes.
struct TurnsPage: View {
  @AccessibilityFocusState private var who: Int?
  @Namespace private var names
  @State private var n = 1
  var body: some View {
    VStack(spacing: 12) {
      Text("who \(who ?? 0)")
      Text("either").accessibilityFocused($who, equals: n).accessibilityAction(named: "Turn") { n = 2 }
      Text("Word").accessibilityLabeledPair(role: .label, id: n, in: names)
      Text("a").accessibilityLabeledPair(role: .content, id: 1, in: names)
      Text("b").accessibilityLabeledPair(role: .content, id: 2, in: names)
      Twins().frame(width: 200, height: 80)
    }
  }
}
/// Two elements with the same words in the same place, one after them, and a slider that is disabled.
struct Twins: UIViewRepresentable {
  func makeUIView(context: Context) -> UIView {
    let v = UIView(), slider = UISlider(frame: CGRect(x: 0, y: 40, width: 200, height: 40))
    slider.accessibilityLabel = "slide"; slider.isEnabled = false
    v.addSubview(slider)
    v.accessibilityElements = ["twin", "twin", "single"].map { s in
      let e = UIAccessibilityElement(accessibilityContainer: v)
      e.accessibilityLabel = s; e.accessibilityFrameInContainerSpace = CGRect(x: 0, y: 0, width: 100, height: 40)
      return e
    } + [slider]
    return v
  }
  func updateUIView(_ v: UIView, context: Context) {}
}

/// Without SwiftUI: a view that is modal, elements that a view draws, and notifications.
struct Kit: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> KitPage { KitPage() }
  func updateUIViewController(_ c: KitPage, context: Context) {}
}
final class Drawn: UIView {
  var log: ((String) -> Void)?
  final class Part: UIAccessibilityElement {
    override func accessibilityElementDidBecomeFocused() { (accessibilityContainer as? Drawn)?.log?("+\(accessibilityLabel!)") }
    override func accessibilityElementDidLoseFocus() { (accessibilityContainer as? Drawn)?.log?("-\(accessibilityLabel!)") }
    override func accessibilityActivate() -> Bool { (accessibilityContainer as? Drawn)?.log?("!\(accessibilityLabel!) \(accessibilityElementIsFocused())"); return true }
  }
  override init(frame: CGRect) {
    super.init(frame: frame)
    accessibilityElements = ["south", "north"].enumerated().map { i, s in
      let p = Part(accessibilityContainer: self)
      p.accessibilityLabel = s; p.accessibilityFrameInContainerSpace = CGRect(x: 0, y: 40 - 40 * i, width: 100, height: 40)
      return p
    }
  }
  required init?(coder: NSCoder) { fatalError() }
}
/// Its view has buttons; what is said to all of a screen its controller hears.
final class OverPage: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .white
    let close = UIButton(type: .system, primaryAction: UIAction(title: "Go back") { [weak self] _ in self?.dismiss(animated: true) })
    close.frame = CGRect(x: 40, y: 200, width: 200, height: 44)
    view.addSubview(close)
  }
}
final class KitPage: UIViewController {
  private let log = UILabel(), drawn = Drawn(), panel = UIView(), stepper = UIStepper(), far = UIScrollView()
  override func accessibilityPerformMagicTap() -> Bool { log.text = "magic"; return true }
  private var words: [String] = [], focus = 0
  override func viewDidLoad() {
    super.viewDidLoad()
    let show = UIButton(type: .system, primaryAction: UIAction(title: "Show panel") { [weak self] _ in
      guard let self else { return }
      panel.isHidden = false
      UIAccessibility.post(notification: .screenChanged, argument: panel)
    })
    let close = UIButton(type: .system, primaryAction: UIAction(title: "Close panel") { [weak self] _ in
      guard let self else { return }
      panel.isHidden = true
      UIAccessibility.post(notification: .layoutChanged, argument: drawn.accessibilityElements?[1])
    })
    // Presented without a word to the reader
    let over = UIButton(type: .system, primaryAction: UIAction(title: "Present") { [weak self] _ in self?.present(OverPage(), animated: true) })
    over.frame = CGRect(x: 40, y: 520, width: 120, height: 44)
    stepper.accessibilityLabel = "steps"; stepper.maximumValue = 1; stepper.frame.origin = CGPoint(x: 200, y: 520)
    stepper.addAction(UIAction { [weak self] _ in self.map { $0.log.text = "steps \(Int($0.stepper.value))" } }, for: .valueChanged)
    // The app puts the cursor on a button that is scrolled away
    let end = UIButton(type: .system, primaryAction: UIAction(title: "Far end") { [weak self] _ in self?.log.text = "far pressed" })
    end.frame = CGRect(x: 0, y: 900, width: 200, height: 44)
    far.frame = CGRect(x: 40, y: 640, width: 300, height: 60); far.contentSize = CGSize(width: 300, height: 950); far.addSubview(end)
    let jump = UIButton(type: .system, primaryAction: UIAction(title: "Jump") { _ in UIAccessibility.post(notification: .layoutChanged, argument: end) })
    jump.frame = CGRect(x: 40, y: 580, width: 120, height: 44)
    let title = UILabel()
    title.text = "panel"
    log.text = "log"; log.accessibilityIdentifier = "log"; log.accessibilityElementsHidden = true
    panel.isHidden = true; panel.accessibilityViewIsModal = true; panel.backgroundColor = .yellow
    drawn.log = { [weak self] s in guard let self else { return }; words.append(s); log.text = words.suffix(4).joined(separator: " ") }
    for (i, v) in [log, drawn, show, panel].enumerated() { v.frame = CGRect(x: 40, y: 120 + 100 * i, width: 300, height: 90); view.addSubview(v) }
    for v in [over, stepper, jump, far] { view.addSubview(v) }
    title.frame = CGRect(x: 0, y: 0, width: 200, height: 40); close.frame = CGRect(x: 0, y: 40, width: 200, height: 44)
    panel.addSubview(title); panel.addSubview(close)
  }
}

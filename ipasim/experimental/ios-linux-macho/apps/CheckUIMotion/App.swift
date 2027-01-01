import SwiftUI
import UIKit

// What moves, what fingers do and what a view says of itself, in the real window. check.py drives it. How values are interpolated is in
// tests/native/Motion.swift; here is that the frames come, that `settle` waits for them, and what the kit has to do with it.

@main
struct CheckUIMotionApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Root() } }
}
struct Root: View {
  @State private var page = 0
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 12) { ForEach(Array(["Moves", "Fingers", "Says", "Drops"].enumerated()), id: \.offset) { i, t in Button(t) { page = i } } }
      switch page {
      case 0: Moves()
      case 1: Fingers()
      case 2: Says()
      default: Drops()
      }
      Spacer(minLength: 0)
    }
  }
}

struct Moves: View {
  @Namespace private var space
  @State private var isWide = false
  @State private var isThere = false
  @State private var isRight = false
  @State private var done = 0
  @State private var beats = 0
  @State private var turn = 0
  var body: some View {
    VStack(spacing: 10) {
      Button("widen") { withAnimation(.linear(duration: 1)) { isWide.toggle() } completion: { done += 1 } }
      HStack(spacing: 0) { Text("left"); Text("right").padding(.leading, isWide ? 200 : 0) }.frame(width: 300, alignment: .leading)
      Text("done \(done)")
      Button("show") { withAnimation(.easeInOut(duration: 0.5)) { isThere.toggle() } }
      if isThere { Text("guest").frame(height: 40).transition(.move(edge: .leading).combined(with: .opacity)) }
      Button("fly") { withAnimation(.snappy) { isRight.toggle() } }
      HStack(spacing: 0) {
        if !isRight { Text("bird").matchedGeometryEffect(id: "bird", in: space) }
        Spacer(minLength: 0)
        if isRight { Text("bird").matchedGeometryEffect(id: "bird", in: space) }
      }.frame(width: 300)
      Button("beat") { beats += 1 }
      PhaseAnimator([0.0, 40.0], trigger: beats) { Text("heart").padding(.leading, $0) } animation: { _ in .spring(duration: 0.3) }.frame(width: 300, alignment: .leading)
      KeyframeAnimator(initialValue: 0.0, trigger: turn) { Text("key \(Int($0.rounded()))") } keyframes: { _ in LinearKeyframe(100, duration: 0.5); LinearKeyframe(30, duration: 0.5) }
      Button("turn") { turn += 1 }
      TimelineView(.periodic(from: .now, by: 0.2)) { c in Ticks(date: c.date) }
    }
  }
}
struct Ticks: View {
  static var n = 0
  let date: Date
  var body: some View { Self.n += 1; return Text(Self.n > 3 ? "ticks" : "waits") }
}

struct Area: Shape { func path(in rect: CGRect) -> Path { Path(rect) } }
struct Fingers: View {
  @State private var said = "nothing"
  @State private var changes = 0
  @GestureState private var pull = CGSize.zero
  @State private var isPressed = false
  @State private var scale = 1.0
  @State private var outer = 0
  @State private var inner = 0
  @State private var together = 0
  @State private var order = ""
  func pad(_ t: String) -> some View { Text(t).frame(width: 300, height: 44).contentShape(Area()) }
  var body: some View {
    VStack(spacing: 4) {
      Text(said); Text("outer \(outer) inner \(inner) both \(together)"); Text("order \(order)")
      Text("pull \(Int(pull.width)) \(Int(pull.height))"); Text(isPressed ? "pressing" : "let go")
      pad("taps").onTapGesture(count: 2) { said = "twice" }.onTapGesture { said = "once" }
      pad("where").onTapGesture { p in said = "at \(Int(p.x)),\(Int(p.y))" }
      pad("press").onLongPressGesture(minimumDuration: 0.4) { said = "long" } onPressingChanged: { isPressed = $0 }
      pad("drag").gesture(DragGesture().updating($pull) { v, s, _ in s = v.translation }.onChanged { _ in changes += 1 }.onEnded { v in
        said = "dragged \(Int(v.translation.width)) \(v.predictedEndTranslation.width > v.translation.width ? "on" : "still") \(changes > 1)"
      })
      pad("pinch").gesture(MagnifyGesture().onEnded { said = String(format: "scale %.1f", $0.magnification) })
      HStack(spacing: 20) { Text("inner").onTapGesture { inner += 1 }; Text("beside") }.frame(width: 300, height: 40).contentShape(Area()).onTapGesture { outer += 1 }
      HStack { Text("simultaneous").onTapGesture { inner += 1 } }.simultaneousGesture(TapGesture().onEnded { together += 1 })
      HStack { Text("priority").onTapGesture { inner += 1 } }.highPriorityGesture(TapGesture().onEnded { outer += 1 })
      Button("button in it") { said = "button" }.padding(6).contentShape(Area()).onTapGesture { said = "not the button" }
      Text("dead").onTapGesture { said = "alive" }.allowsHitTesting(false)
      pad("sequence").gesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture()).onChanged { v in
        switch v { case .first: order += "1"; case .second(_, nil): order += "2"; case .second(_, .some): if !order.hasSuffix("3") { order += "3" } }
      }.onEnded { _ in order += "e" })
      Scroller { VStack(spacing: 0) { ForEach(0 ..< 12) { i in Text("row \(i)").frame(width: 300, height: 40).contentShape(Area()).onTapGesture { said = "tapped row \(i)" } } } }.frame(width: 300, height: 100)
    }
  }
}
/// The kit's scroll view with a tree of ours in it.
struct Scroller<Content: View>: UIViewControllerRepresentable {
  @ViewBuilder var content: Content
  func makeUIViewController(context: Context) -> UIViewController {
    let c = UIViewController(), s = UIScrollView(), h = UIHostingController(rootView: content)
    c.view = s; c.addChild(h); s.addSubview(h.view); h.view.frame = CGRect(x: 0, y: 0, width: 300, height: 480); s.contentSize = h.view.frame.size
    return c
  }
  func updateUIViewController(_ c: UIViewController, context: Context) { (c.children.first as? UIHostingController<Content>)?.rootView = content }
}

struct Says: View {
  @State private var n = 0
  var body: some View {
    VStack(spacing: 10) {
      Button("x") { n += 1 }.accessibilityLabel("Close the box").accessibilityHint("closes").accessibilityIdentifier("close")
      Text("★★★").accessibilityLabel(Text("Rating")).accessibilityValue("3 of 5")
      HStack { Text("one"); Text("two") }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pair")
      Text("secret").accessibilityHidden(true).accessibilityIdentifier("hidden")
      Text("count \(n)")
      Text("acts").accessibilityAction(named: "Add") { n += 10 }.accessibilityIdentifier("acts")
      Button("act") { print("acts:", find("acts").map { v in (v.accessibilityCustomActions ?? []).map { a in "\(a.name) \(a.actionHandler?(a) ?? false)" }.joined() } ?? "none")
        print("hidden:", find("hidden")?.accessibilityElementsHidden == true, find("pair")?.accessibilityTraits.contains(.header) == true) }
    }.sensoryFeedback(.success, trigger: n)
  }
  func find(_ id: String) -> UIView? {
    func go(_ v: UIView) -> UIView? { v.accessibilityIdentifier == id ? v : v.subviews.lazy.compactMap(go).first }
    return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first.flatMap(go)
  }
}
struct Drops: View {
  @State private var got = "empty"
  @State private var isOver = false
  @State private var paint: Color.Resolved?
  var body: some View {
    VStack(spacing: 40) {
      Text("cargo").padding(20).contentShape(Area()).draggable("a crate")
      Text(isOver ? "over" : got).frame(width: 300, height: 80).contentShape(Area()).dropDestination(for: String.self) { s, _ in got = "got \(s.joined())"; return true } isTargeted: { isOver = $0 }
      Text("paint").padding(20).contentShape(Area()).draggable(Color(.sRGB, red: 0.5, green: 0.25, blue: 1, opacity: 1))
      Text(paint.map { "painted \(Int($0.red * 4)) \(Int($0.green * 4)) \(Int($0.blue * 4))" } ?? "bare").frame(width: 300, height: 80).contentShape(Area())
        .dropDestination(for: Color.self) { c, _ in paint = c.first?.resolve(in: EnvironmentValues()); return true }
    }
  }
}

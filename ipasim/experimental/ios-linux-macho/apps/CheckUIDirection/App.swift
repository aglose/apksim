// What is right only from left to right, at the default text size, upright, or in one locale's digits.
import SwiftUI
import UIKit

// A page for each, opened by its name in a URL: checkuidirection://Fills.
@main
struct CheckUIDirectionApp: App {
  var body: some Scene { WindowGroup { Pages() } }
}
struct Pages: View {
  private static let names = [
    "Fills", "Leaves", "Around", "Digits", "Rows", "Tabs", "Points", "Frames"
  ]
  @State private var page = "none"
  var body: some View {
    Group {
      switch page {
      case "Fills": Fills()
      case "Leaves": Leaves()
      case "Around": Around()
      case "Digits": Digits()
      case "Rows": Rows()
      case "Tabs": Bars()
      case "Points": Points()
      case "Frames": Frames()
      default:
        // Named here too, so that random taps (tests/monkey.py) get to them.
        VStack(spacing: 4) { Text("page \(page)"); ForEach(Self.names, id: \.self) { n in Button(n) { page = n } } }
      }
    }
    .onOpenURL { page = $0.host ?? "none" }
  }
}

// MARK: What fills, or stands at a point of its view

struct Fills: View {
  @State private var turned = false
  var body: some View {
    VStack(spacing: 10) {
      Button("Turn") { turned.toggle() }
      row("gradient") { LinearGradient(stops: [.init(color: .red, location: 0.4), .init(color: .white, location: 0.6)], startPoint: .leading, endPoint: .trailing) }
      row("radial") { RadialGradient(stops: [.init(color: .red, location: 0.9), .init(color: .white, location: 1)], center: .leading, startRadius: 0, endRadius: 100) }
      row("scaled") { Color.red.scaleEffect(x: 0.25, anchor: .leading) }
      row("visual") { Color.red.visualEffect { e, _ in e.scaleEffect(x: 0.25, anchor: .leading) } }
      row("slider") { Slider(value: .constant(0.5)).tint(.red) }
      row("progress") { ProgressView(value: 0.5).tint(.red) }
      row("gauge") { Gauge(value: 0.5) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).tint(.red) }
      row("symbol") { Image(systemName: "rectangle.portrait.and.arrow.forward").resizable().foregroundStyle(.red) }
      row("word") { Text(Image(systemName: "rectangle.portrait.and.arrow.forward")).font(.system(size: 26)).foregroundStyle(.red) }
    }
  }
  /// The name stays where it is; what is beside it is 200 wide and begins 110 further on.
  private func row<C: View>(_ name: String, @ViewBuilder _ content: () -> C) -> some View {
    HStack(spacing: 0) {
      Text(name).frame(width: 110, alignment: .leading)
      content().environment(\.layoutDirection, turned ? .rightToLeft : .leftToRight).frame(width: 200, height: 30).background(Color.white)
    }.frame(width: 310)
  }
}

// MARK: Pages of a TabView, turned and with the screen on its side

struct Leaves: View {
  @State private var turned = true
  @State private var at = 0
  var body: some View {
    VStack {
      HStack { Button("Turn") { turned.toggle() }; Button("Last") { at = 2 }; Text("at \(at)") }
      TabView(selection: $at) { ForEach(0 ..< 3) { i in Text("leaf \(i)").frame(maxWidth: .infinity, maxHeight: .infinity).tag(i) } }
        .tabViewStyle(.page).environment(\.layoutDirection, turned ? .rightToLeft : .leftToRight)
    }
  }
}

// MARK: What an app has set around a stack reaches its pages and its sheets

struct Around: View {
  var body: some View {
    NavigationStack {
      VStack(spacing: 12) { NavigationLink("Further") { Says(name: "page") }; Says(name: "root"); Sheet() }.navigationTitle("Around")
    }
    .environment(\.layoutDirection, .rightToLeft).dynamicTypeSize(.xLarge)
  }
}
struct Sheet: View {
  @State private var isShown = false
  var body: some View { Button("Sheet") { isShown = true }.sheet(isPresented: $isShown) { Says(name: "sheet"); Button("Close") { isShown = false } } }
}
struct Says: View {
  let name: String
  @Environment(\.layoutDirection) private var direction
  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.verticalSizeClass) private var height
  var body: some View { Text("\(name) \(direction == .rightToLeft ? "right" : "left") \(String(describing: size)) \(height == .compact ? "low" : "high")") }
}

// MARK: Numbers that no text of the app says

struct Digits: View {
  @State private var days: Set<DateComponents> = []
  private let start = Date()
  var body: some View {
    VStack {
      List { Text("Mail").badge(12) }.frame(height: 90)
      ProgressView(timerInterval: start.addingTimeInterval(-7200) ... start.addingTimeInterval(-3600), countsDown: false)
      MultiDatePicker("Days", selection: $days)
    }.environment(\.locale, Locale(identifier: "ar_EG"))
  }
}

// MARK: Rows, the bar of tabs, and what points at a view

struct Rows: View {
  @State private var isOpen = false
  @State private var days: Set<DateComponents> = []
  @State private var done = "nothing"
  var body: some View {
    NavigationStack {
      List {
        Text("done \(done)")
        NavigationLink("further") { Text("there") }
        DisclosureGroup("group", isExpanded: $isOpen) { Text("inside") }
        Text("slides").swipeActions(edge: .trailing) { Button("Bin") { done = "bin" }.tint(.red) }.swipeActions(edge: .leading) { Button("Pin") { done = "pin" }.tint(.green) }
        Text("many").badge(3)
        MultiDatePicker("Days", selection: $days)
      }
      .navigationTitle("Rows").toolbar { ToolbarItem(placement: .topBarTrailing) { Button("tool") {} } }
    }
    .environment(\.layoutDirection, .rightToLeft)
  }
}
struct Bars: View {
  @State private var turned = true
  var body: some View {
    TabView {
      Tab("One", systemImage: "1.circle") { Button("Turn") { turned.toggle() } }.badge(12)
      Tab("Two", systemImage: "2.circle") { Text("second") }
    }
    .environment(\.layoutDirection, turned ? .rightToLeft : .leftToRight).environment(\.locale, Locale(identifier: "ar_EG"))
  }
}
struct Points: View {
  @State private var shown: String?
  var body: some View {
    VStack(spacing: 60) {
      button("corner", .point(.bottomTrailing), .top)
      button("side", .rect(.bounds), .leading)
    }
    .environment(\.layoutDirection, .rightToLeft)
  }
  private func button(_ name: String, _ anchor: PopoverAttachmentAnchor, _ edge: Edge) -> some View {
    Button(name) { shown = name }.frame(width: 120, height: 40).background(.yellow)
      .popover(isPresented: Binding(get: { shown == name }, set: { if !$0 { shown = nil } }), attachmentAnchor: anchor, arrowEdge: edge) { Text("at \(name)").padding().presentationCompactAdaptation(.popover) }
  }
}

// MARK: Places that are reckoned from frames: those are as on the screen from right to left too

struct Frames: View {
  @Namespace private var space
  private struct Anchored: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
  }
  var body: some View {
    VStack(spacing: 30) {
      HStack(spacing: 20) { Text("first"); Text("marked").anchorPreference(key: Anchored.self, value: .bounds) { $0 }; Spacer() }
        .overlayPreferenceValue(Anchored.self) { a in GeometryReader { g in if let a { Color.red.opacity(0.5).frame(width: g[a].width, height: g[a].height).offset(x: g[a].minX, y: g[a].minY) } } }
      HStack { Color.red.frame(width: 60, height: 30).offset(x: 40); Spacer() }.accessibilityElement().accessibilityIdentifier("offset")
      HStack { Color.red.frame(width: 60, height: 30).visualEffect { e, _ in e.offset(x: 40) }; Spacer() }.accessibilityElement().accessibilityIdentifier("effect")
      GlassEffectContainer {
        HStack(spacing: 40) {
          ForEach(0 ..< 3) { i in Text("p\(i)").frame(width: 50, height: 50).glassEffect(.regular.tint(i < 2 ? .red : .blue)).glassEffectUnion(id: i < 2 ? 0 : 1, namespace: space) }
          Spacer()
        }
      }
      HStack(spacing: 0) { Color.red; Color.blue }.frame(height: 60).accessibilityElement().accessibilityIdentifier("extended").backgroundExtensionEffect().safeAreaPadding(.leading, 50)
    }
    .environment(\.layoutDirection, .rightToLeft)
  }
}

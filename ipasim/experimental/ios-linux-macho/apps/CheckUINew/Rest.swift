// Values and small modifiers, each with something that shows what became of it.
import SwiftUI

/// Twice as high as the text, which is drawn in the lower half, and with a red line under each line of it.
struct Lowered: TextRenderer {
  func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize { let z = text.sizeThatFits(proposal); return CGSize(width: z.width, height: z.height * 2) }
  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    let high = layout.reduce(0) { $0 + $1.typographicBounds.rect.height }
    print("wrapped \(layout.count > 1) truncated \(layout.isTruncated)")
    context.translateBy(x: 0, y: high)
    for line in layout {
      let r = line.typographicBounds.rect
      context.fill(Path(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1)), with: .color(.red))
      context.draw(line)
    }
  }
}
struct Worded: View {
  private let words = "some words that need more than one line here"
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text(words).frame(width: 160).accessibilityIdentifier("plain")
      Text(words).textRenderer(Lowered()).frame(width: 160).accessibilityIdentifier("lowered")
      Group {
        Text("שלום לכולם\nעולם").multilineTextAlignment(strategy: .writingDirectionBased).accessibilityIdentifier("by words")
        Text("שלום לכולם\nעולם").multilineTextAlignment(strategy: .layoutBased).accessibilityIdentifier("by layout")
      }
      .frame(width: 200, alignment: .leading).background(.yellow)
      Text("one, two!").accessibilityIdentifier("turned").writingDirection(strategy: .layoutBased).environment(\.layoutDirection, .rightToLeft)
    }
  }
}

struct Colors: View {
  @Environment(\.self) private var all
  var body: some View {
    let c = Color(.sRGBLinear, red: 0.8, green: 0.4, blue: 0.2), r = c.resolve(in: all), d = c.exposureAdjust(-1).resolve(in: all), h = c.resolveHDR(in: all)
    VStack {
      Text("darker \(near(d.linearRed, r.linearRed / 2)) \(near(d.linearGreen, r.linearGreen / 2)) \(near(d.opacity, 1))")
      Text("hdr \(near(h.linearBlue, 0.2)) \(h.headroom.map { "\($0)" } ?? "none")")
      Text("ways \(HorizontalDirection.allCases.count) \(VerticalDirection.Set.all.contains(.up)) \(HorizontalDirection.Set(.leading).contains(.trailing))")
      Text("contexts \(all.appearsActive) \(all.supportsRemoteScenes) \(all.writingToolsBehavior == nil)")
      Rectangle().fill(.blue).frame(width: 60, height: 60).clipShape(.rect(corners: .fixed(30))).accessibilityIdentifier("round")
    }
  }
  private func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.02 }
}

struct Snaps: View {
  @State private var at: Int? = 0
  var body: some View {
    VStack {
      Text("page at \(at ?? -1)")
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) { ForEach(0 ..< 5) { i in Text("board \(i)").containerRelativeFrame(.horizontal) } }.scrollTargetLayout()
      }
      .scrollTargetBehavior(AnyScrollTargetBehavior(.paging)).scrollPosition(id: $at).frame(height: 300).background(.yellow)
    }
  }
}

struct Finding: View {
  enum Place { case search, other }
  @State private var text = "cat dog"
  @State private var selection: TextSelection?
  @FocusState private var place: Place?
  private var chosen: String {
    guard case .selection(let r) = selection?.indices else { return "nothing" }
    return "\(r.lowerBound.utf16Offset(in: text)) \(r.upperBound.utf16Offset(in: text))"
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        Text("in \(place.map { "\($0)" } ?? "none")")
        Button("find") { place = .search }
        Button("select") { selection = TextSelection(range: text.startIndex ..< (text.index(text.startIndex, offsetBy: 3, limitedBy: text.endIndex) ?? text.endIndex)) }
        Button("end") { selection = TextSelection(insertionPoint: text.endIndex) }
        Button("stop") { place = nil }
        Text("at \(chosen)")
      }
      .navigationTitle("Kinds")
      .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always)).searchFocused($place, equals: .search).searchSelection($selection)
      .searchPresentationToolbarBehavior(.avoidHidingContent)
      .searchSuggestions { Text("never").searchCompletion("never") }.searchSuggestions(.hidden, for: .content)
    }
  }
}

struct Accepted: View {
  @Namespace private var space
  @State private var said = "nothing"
  @State private var pressed = 0
  var body: some View {
    VStack(spacing: 16) {
      Text("said \(said)")
      Text("tapped").gesture(TapGesture().onEnded { said = "tap" }, name: "a tap")
      Text("both").simultaneousGesture(TapGesture().onEnded { said = "both" }, name: "both")
      Text("off").highPriorityGesture(TapGesture().onEnded { said = "off" }, name: "off", isEnabled: false)
      Button("glass") { pressed += 1; said = "glass \(pressed)" }.buttonStyle(.glass(.regular))
        .sensoryFeedback(.press(.button), trigger: pressed).sensoryFeedback(.release(.slider), trigger: pressed).sensoryFeedback(.selection, trigger: pressed)
      Text("source").matchedTransitionSource(id: 1, in: space) { $0.background(.red).clipShape(.rect(cornerRadius: 8)).shadow(radius: 2) }
      Text("spoken").accessibilityActions(category: .edit) { Button("Shorten") { said = "shortened" } }
        .accessibilityScrollStatus("page 1", isEnabled: true).accessibilityDragPoint(.center, description: "all of it").accessibilityDropPoint(.top, description: "above")
      Text("scrolled").scrollInputBehavior(.enabled, for: .handGestureShortcut).onInteractiveResizeChange { _ in said = "resized" }.allowsWindowActivationEvents()
      Image(systemName: "wifi", variableValue: 0.5).symbolVariableValueMode(.draw)
    }
  }
}

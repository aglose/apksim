// What published apps do that no page of ours did before: each of these stopped one, or spoiled its screen.
import SwiftUI
import UIKit

struct AsPublished: View {
  let name: String
  var body: some View {
    switch name {
    case "Tabs": SomeTabs()
    case "ChosenTabs": ChosenTabs()
    case "Wrapped": Wrapped()
    case "Frames": Frames()
    case "Typing": Typing()
    case "LowSheet": LowSheet()
    case "Heights": Heights()
    case "Outline": Outline()
    case "SplitStyles": SplitStyles()
    case "Overflow": Overflow()
    case "DragAround": DragAround()
    case "HoldAround": HoldAround()
    case "EdgeSwipe": EdgeSwipe()
    case "RowGestures": RowGestures()
    case "TagMenu": TagMenu()
    default: Text("no page \(name)")
    }
  }
}

// MARK: Tabs. The builder gives the `_identifiedView` of each and not the tab

struct SomeTabs: View {
  @State private var hasMore = false
  var body: some View {
    TabView {
      Tab("First", systemImage: "1.circle") { Button("More tabs") { hasMore = true } }
      if hasMore { Tab("Extra", systemImage: "star") { Text("the extra one") } }
      if hasMore { Tab("Yes", systemImage: "checkmark") { Text("has more") } } else { Tab("No", systemImage: "xmark") { Text("has no more") } }
      Tab(role: .search) { Text("searching") }
      Tab { Text("own label") } label: { Label("Own", systemImage: "leaf") }
    }
  }
}
struct ChosenTabs: View {
  enum Page: Hashable { case a, b, each(Int) }
  @State private var page = Page.b
  var body: some View {
    TabView(selection: $page) {
      Tab("Aa", systemImage: "a.circle", value: Page.a) { Text("page a") }
      Tab("Bb", systemImage: "b.circle", value: Page.b) { Button("page b") { page = .each(2) } }
      ForEach(1 ..< 3, id: \.self) { n in Tab("Each \(n)", systemImage: "circle", value: Page.each(n)) { Text("each page \(n)") } }
    }
  }
}

// MARK: A scroll view in a view that some modifier makes, below a bar

struct Wrapped: View {
  @State private var kind = 0
  @State private var n = 0
  var rows: some View { ScrollView { VStack(alignment: .leading) { ForEach(0 ..< 60) { Text("row \($0)").frame(maxWidth: .infinity, alignment: .leading) } } } }
  @ViewBuilder var page: some View {
    switch kind {
    case 0: rows
    case 1: rows.accessibilityIdentifier("rows")
    case 2: rows.simultaneousGesture(TapGesture().onEnded { n += 1 })
    case 3: rows.accessibilityIdentifier("rows").simultaneousGesture(DragGesture().onEnded { _ in n += 1 }).onTapGesture { n += 1 }
    case 4: rows.opacity(0.9).contextMenu { Button("Menu") {} }
    case 5: rows.accessibilityElement(children: .contain).allowsHitTesting(true).disabled(false).id(kind)
    case 6: rows.compositingGroup().clipped().shadow(radius: 1)
    case 7: rows.onDrag { NSItemProvider() }.hoverEffect().focusable()
    default: List { ForEach(0 ..< 60) { Text("row \($0)") } }.accessibilityIdentifier("rows").simultaneousGesture(TapGesture().onEnded { n += 1 })
    }
  }
  var body: some View {
    NavigationStack {
      page.navigationTitle("Kind \(kind)").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Another") { kind += 1 } } }
    }
  }
}

// MARK: Keyframes, whose content is @Sendable

struct Frames: View {
  struct Place { var x = 0.0, scale = 1.0 }
  @State private var n = 0
  var body: some View {
    VStack(spacing: 40) {
      Button("Go") { n += 1 }
      Text("box").keyframeAnimator(initialValue: Place(), trigger: n) { v, p in v.offset(x: p.x).scaleEffect(p.scale) } keyframes: { _ in
        KeyframeTrack(\.x) { LinearKeyframe(80, duration: 0.2); LinearKeyframe(60, duration: 0.1) }
        KeyframeTrack(\.scale) { CubicKeyframe(1.2, duration: 0.2); CubicKeyframe(1, duration: 0.1) }
      }
    }
  }
}

// MARK: The keyboard

struct Typing: View {
  @State private var text = ""
  var body: some View {
    VStack { TextField("Type here", text: $text); Spacer(); Text("at the end") }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.red)
  }
}
struct LowSheet: View {
  @State private var isOpen = false
  @State private var text = ""
  @FocusState private var isTyping: Bool
  var body: some View {
    Button("Open low") { isOpen = true }.sheet(isPresented: $isOpen) {
      VStack { Text("top of the sheet"); Button("Type") { isTyping = true }; Button("Done") { isTyping = false }; Spacer(); TextField("In the sheet", text: $text).focused($isTyping) }.padding(20)
        .presentationDetents([.medium])
    }
  }
}

/// Sheets whose heights are said, with the keyboard up.
struct Heights: View {
  @State private var isSmall = false
  @State private var isTall = false
  @State private var height = PresentationDetent.large
  @State private var text = ""
  @FocusState private var isTyping: Bool
  private var content: some View {
    VStack { Text("top of it"); Text(height == .large ? "is large" : "is lower"); Button("Type") { isTyping = true }; TextField("In it", text: $text).focused($isTyping); Spacer() }.padding(20)
  }
  var body: some View {
    VStack {
      Button("Open small") { isSmall = true }.sheet(isPresented: $isSmall) { content.presentationDetents([.height(200)]) }
      Button("Open tall") { height = .large; isTall = true }.sheet(isPresented: $isTall) {
        content.presentationDetents([.height(500), .large], selection: $height).presentationBackgroundInteraction(.enabled(upThrough: .height(500)))
      }
    }
  }
}

// MARK: One root, and what only its attributes hid from apps

struct Outline: View {
  struct Item: Identifiable { let id: String; var children: [Item]? }
  let tree = Item(id: "root", children: [Item(id: "leaf"), Item(id: "branch", children: [Item(id: "twig")])])
  @State private var picked = 2
  var body: some View {
    List {
      OutlineGroup(tree, children: \.children) { Text($0.id) }
      Picker("Pick", selection: $picked) { Text("one").tag(1); Text("two").tag(2) }.pickerStyle(.segmented)
      Text("picked \(picked)")
    }
  }
}
struct SplitStyles: View {
  @State private var isBalanced = true
  @ViewBuilder var split: some View { NavigationSplitView { Text("side") } detail: { Text("detail") } }
  var body: some View {
    if isBalanced { split.navigationSplitViewStyle(.balanced).overlay(alignment: .bottom) { Button("Prominent") { isBalanced = false } } } else { split.navigationSplitViewStyle(.prominentDetail) }
  }
}

// MARK: What stands in the menu of a bar

struct Overflow: View {
  @State private var said = "nothing"
  var body: some View {
    NavigationStack {
      Text("said \(said)").navigationTitle("Bar").toolbar {
        ToolbarItem(placement: .topBarTrailing) { Button("Beside") { said = "beside" } }.visibilityPriority(.high)
        ToolbarOverflowMenu { Button("Hidden away") { said = "hidden" } }
      }
      .navigationBarTitleDisplayMode(.inline).toolbarTitleMenu { Button("Of the title") { said = "title" } }
    }
  }
}

// MARK: A drag around a scroll view, and one that begins at the edge of the screen on a row with actions

struct DragAround: View {
  @State private var said = "nothing"
  var body: some View {
    VStack {
      Text("dragged \(said)")
      ScrollView { VStack { ForEach(0 ..< 60) { n in Text("row \(n)").frame(maxWidth: .infinity).onTapGesture { said = "row \(n)" } } } }
        .gesture(DragGesture(minimumDistance: 4).onEnded { said = $0.translation.width < 0 ? "left" : "right" })
    }
  }
}
/// Gestures of a card on the scroll view in it: a finger that rests is theirs, one that moves is the scroll view's.
struct HoldAround: View {
  @State private var kind = 0
  @State private var said = "nothing"
  private var tags: some View { ScrollView(.horizontal) { HStack { ForEach(0 ..< 30) { Text("tag \($0)").frame(width: 60, height: 80) } } }.padding(20).background(.yellow) }
  @ViewBuilder private var card: some View {
    switch kind {
    case 0: tags.onLongPressGesture { said = "long" }
    case 1: tags.gesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture()).onChanged { if case .second(true, _) = $0 { said = "held" } })
    case 2: tags.gesture(LongPressGesture().onEnded { _ in said = "long" }.exclusively(before: DragGesture().onEnded { _ in said = "dragged" }))
    case 3: tags.gesture(LongPressGesture().onEnded { _ in said = "long" }.simultaneously(with: DragGesture().onEnded { _ in said = "dragged" }))
    default: tags.gesture(AnyGesture(LongPressGesture().map { _ in 1 }).onEnded { _ in said = "long" })
    }
  }
  var body: some View {
    VStack(spacing: 30) {
      HStack { Text("kind \(kind): \(said)"); Button("Next") { kind += 1; said = "nothing" } }
      card.id(kind)
    }
  }
}
struct RowGestures: View {
  @State private var kind = 0
  @State private var said = "nothing"
  @ViewBuilder func row(_ n: Int) -> some View {
    let t = Text("row \(n)").frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
    switch kind {
    case 0: t.onTapGesture { said = "tap" }.onLongPressGesture { said = "long" }
    case 1: t.onLongPressGesture(minimumDuration: 0.4) { said = "long" } onPressingChanged: { _ in }
    case 2: t.onTapGesture(count: 2) { said = "twice" }.onTapGesture { said = "tap" }
    case 3: t.gesture(LongPressGesture().onEnded { _ in said = "long" }.exclusively(before: TapGesture().onEnded { said = "tap" }))
    case 4: t.onTapGesture { said = "tap" }.contextMenu { Button("Menu") {} }
    case 5: t.simultaneousGesture(LongPressGesture().onEnded { _ in said = "long" }).onTapGesture { said = "tap" }
    case 6: t.gesture(TapGesture(count: 2).onEnded { said = "twice" }.exclusively(before: TapGesture().onEnded { said = "tap" }))
    case 7: t.textSelection(.enabled).onTapGesture { said = "tap" }.accessibilityAddTraits(.isButton)
    case 8: t.gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { _ in said = "either" })
    default: t.gesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture()).onEnded { _ in said = "moved" })
    }
  }
  var body: some View {
    VStack {
      HStack { Text("kind \(kind): \(said)"); Button("Next") { kind += 1; said = "nothing" } }
      ScrollView { VStack { ForEach(0 ..< 60) { row($0) } } }.id(kind)
    }
  }
}
struct EdgeSwipe: View {
  @State private var path = [1]
  @State private var said = "nothing"
  var body: some View {
    NavigationStack(path: $path) {
      Text("the root, \(said)").navigationTitle("Root").navigationDestination(for: Int.self) { _ in
        List(0 ..< 20) { n in Text("line \(n)").swipeActions(edge: .leading) { Button("Do") { said = "did \(n)" } } }.navigationTitle("Lines")
      }
    }
  }
}

// MARK: The tags of strings as Xcode 16 writes them into an app: two traits, one for the optional

extension View {
  func asXcode<V: Hashable>(tag: V) -> some View { _trait(TagValueTraitKey<V>.self, .tagged(tag))._trait(TagValueTraitKey<V?>.self, .tagged(tag)) }
}
struct TagMenu: View {
  @State private var layout = "list"
  @State private var maybe: String? = "grid"
  var body: some View {
    NavigationStack {
      VStack {
        Text("as \(layout), \(maybe ?? "none")")
        // The app is made for iOS 18, and is told that this is it.
        Text("on \(UIDevice.current.systemVersion), \(ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 18, minorVersion: 1, patchVersion: 0)))")
      }.navigationTitle("Files").toolbar {
        ToolbarItemGroup(placement: .topBarTrailing) {
          Menu("Layout", systemImage: "square.grid.2x2") {
            Picker("Layout", selection: $layout) { Text("List").asXcode(tag: "list"); Text("Grid").asXcode(tag: "grid") }
          }
          Menu("Maybe", systemImage: "circle") {
            Picker("Maybe", selection: $maybe) { Text("A list").asXcode(tag: "list"); Text("A grid").asXcode(tag: "grid") }
          }
        }
      }
    }
  }
}

import SwiftUI

/// A title that the user can change, with a menu and what the document is.
struct Title: View {
  @State private var name = "Notes"
  @State private var state = "nothing"
  var body: some View {
    NavigationStack {
      VStack { Text("called \(name), \(state)") }
        .navigationTitle($name).navigationBarTitleDisplayMode(.inline)
        .navigationDocument(URL(string: "https://example.com/notes")!)
        .toolbar { ToolbarTitleMenu { RenameButton(); Button("Copy it") { state = "copied" } } }
    }
  }
}
struct Minimized: View {
  @State private var text = ""
  var body: some View {
    NavigationStack { Text("looking for \(text)").navigationTitle("Kinds").searchable(text: $text, prompt: "find a kind").searchToolbarBehavior(.minimize) }
  }
}
/// Rows that are swiped, in no list; and bars whose edge is hard or not there.
struct Loose: View {
  @State private var rows = ["one", "two", "three"]
  var body: some View {
    ScrollView {
      LazyVStack(spacing: 8) {
        ForEach(rows, id: \.self) { r in
          Text("row \(r)").frame(maxWidth: .infinity, minHeight: 60).background(Color.yellow)
            .swipeActions { Button("Drop", role: .destructive) { rows.removeAll { $0 == r } } }
        }
      }
    }
    .swipeActionsContainer()
  }
}
struct Edges: View {
  var body: some View {
    NavigationStack {
      List { ForEach(0 ..< 30, id: \.self) { i in Text("line \(i)").listRowSeparator(i == 0 ? .visible : .automatic, edges: .top).listRowSeparatorTint(i == 0 ? .red : nil, edges: .top) } }
        .listStyle(.plain).navigationTitle("Edges").navigationBarTitleDisplayMode(.inline)
        .scrollEdgeEffectStyle(.hard, for: .top)
    }
  }
}
/// Scrolled by the app while it goes on by itself, and content that grows without a move.
struct Moves: View {
  @State private var place = ScrollPosition(edge: .top)
  @State private var rows = 100
  @State private var at = 0.0
  @State private var phase = "idle"
  var body: some View {
    ScrollView { VStack(spacing: 0) { ForEach(0 ..< rows, id: \.self) { Text("m\($0)").frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40) } } }
      .scrollPosition($place).defaultScrollAnchor(.bottom, for: .sizeChanges)
      .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { at = $1 }
      .onScrollPhaseChange { phase = $1 == .idle ? "idle" : "moving" }
    Text("at \(Int(at)) \(phase)")
    HStack {
      Button("stop") { place.scrollTo(y: 100) }
      Button("go on") { var t = Transaction(); t.scrollPositionUpdatePreservesVelocity = true; withTransaction(t) { place.scrollTo(y: 100) } }
      Button("end") { place.scrollTo(edge: .bottom) }
      Button("more") { rows += 10 }
      Button("quietly") { var t = Transaction(); t.scrollContentOffsetAdjustmentBehavior = .disabled; withTransaction(t) { rows += 10 } }
    }
  }
}
struct Pan: UIGestureRecognizerRepresentable {
  let space: NamedCoordinateSpace, tell: (String) -> Void
  func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }
  func handleUIGestureRecognizerAction(_ g: UITapGestureRecognizer, context: Context) {
    let a = context.converter.location(in: space), b = context.converter.localLocation, c = context.converter.convert(globalPoint: context.converter.location(in: .global), to: space)
    tell("\(Int(a.x - b.x)) \(Int(a.y - b.y)) \(abs(a.x - c.x) < 0.5 && abs(a.y - c.y) < 0.5)")
  }
}
struct Named: View {
  @State private var said = "nothing"
  @State private var isInspected = false
  var body: some View {
    VStack {
      Color.green.frame(width: 100, height: 100).gesture(Pan(space: .named("box")) { said = $0 }).padding(.leading, 30).padding(.top, 20).coordinateSpace(.named("box")).accessibilityIdentifier("target")
      Text("moved \(said)")
      Text(isInspected ? "inspected" : "alone")
    }
    .inspector(isPresented: $isInspected) { Text("inside") }
  }
}

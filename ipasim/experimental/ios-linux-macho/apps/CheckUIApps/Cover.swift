import SwiftUI

/// A page that comes over everything, by a transition of its own, and colours the whole screen.
struct Cover: View {
  @State private var isShown = false
  var body: some View {
    ZStack(alignment: .bottom) {
      TabView { Text("below").tabItem { Label("One", systemImage: "star") } }
      if isShown {
        VStack { Text("above"); Spacer() }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background { Color.red.ignoresSafeArea() }
          .offset(y: 0)
          .gesture(DragGesture().onEnded { _ in isShown = false })
          .transition(.upwards)
          .zIndex(1)
      } else {
        Button("Cover") { withAnimation(.spring(duration: 0.4, bounce: 0.15)) { isShown = true } }.padding(.bottom, 80)
      }
    }
  }
}
struct Upwards: Transition {
  func body(content: Content, phase: TransitionPhase) -> some View {
    GeometryReader { g in content.offset(y: phase.isIdentity ? 0 : g.size.height).opacity(phase == .didDisappear ? 0.6 : 1) }
  }
}
extension Transition where Self == Upwards { static var upwards: Self { Upwards() } }

/// A list goes on under what is at its edge, and its last row can be scrolled above it.
struct Beneath: View {
  var body: some View {
    List {
      ForEach(0 ..< 30) { Text("row \($0)") }
    }
    .safeAreaInset(edge: .top) { Text("over").frame(maxWidth: .infinity).frame(height: 60) }
    .safeAreaInset(edge: .bottom) { Text("under").frame(maxWidth: .infinity).frame(height: 100) }
  }
}

/// What fills a square is one also when it is there only later.
struct Square: View {
  @State private var isLate = false
  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))]) {
        ForEach(0 ..< 2) { n in
          Group { if isLate { Text("late \(n)") } else { ProgressView() } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(.yellow)
            .accessibilityElement(children: .combine)
          }
      }
      Text("below the squares")
    }
    .task { try? await Task.sleep(for: .seconds(1)); isLate = true }
  }
}

/// Bars whose items stand in views of ours: they come and go, with a search and with the next page.
struct Bars: View {
  @State private var words = ""
  var body: some View {
    NavigationStack {
      List { NavigationLink("next page") { Text("no bars here") } }
        .navigationTitle("Bars")
        .searchable(text: $words, prompt: "words")
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) { Menu("More", systemImage: "ellipsis.circle") { Button("One more") {} } }
          ToolbarItem(placement: .bottomBar) { VStack { Text("two lines").font(.caption); Text("at the bottom").font(.caption) }.frame(maxWidth: .infinity) }
        }
    }
  }
}

/// On its way out and in, what `blurReplace` changes has soft edges.
struct Replace: View {
  @State private var isBlue = false
  var body: some View {
    ZStack {
      if isBlue { Color.blue.frame(width: 200, height: 200).transition(.blurReplace) } else { Color.red.frame(width: 200, height: 200).transition(.blurReplace) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .bottom) { Button("Swap") { withAnimation(.linear(duration: 3)) { isBlue.toggle() } } }
  }
}

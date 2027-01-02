// Text fields: on a page that is pushed, on Return, and above the keyboard.
import SwiftUI

struct Fields: View {
  @State private var note = "vertical text"
  @State private var empty = ""
  @State private var few = "limit"
  @State private var editor = "editor"
  var body: some View {
    NavigationStack {
      List {
        NavigationLink("open fields") {
          VStack(spacing: 12) {
            TextField("a", text: $note, axis: .vertical).accessibilityIdentifier("note")
            TextField("holder", text: $empty, axis: .vertical).accessibilityIdentifier("empty")
            TextField("c", text: $few, axis: .vertical).lineLimit(3...6).accessibilityIdentifier("few")
            TextField("d", text: $few, axis: .vertical).textFieldStyle(.roundedBorder).accessibilityIdentifier("bordered")
            TextEditor(text: $editor).frame(height: 60).accessibilityIdentifier("editor")
            Spacer()
          }
          .padding().navigationTitle("Notes")
        }
      }
      .navigationTitle("Root")
    }
  }
}

/// Rows with names of the app's, and the frame set before the name; a field at the bottom that keeps the keyboard.
struct Chat: View {
  @State private var lines = (0 ..< 40).map { "line \($0)" }
  @State private var text = ""
  @FocusState private var isTyping: Bool
  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(lines, id: \.self) { l in Text(l).frame(maxWidth: .infinity, minHeight: 44).id("the " + l) }
          Color.clear.frame(height: 1).id("end").padding(.top, 4)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        HStack {
          TextField("message", text: $text).focused($isTyping).onSubmit { lines.append("said \(text)"); text = ""; isTyping = true; reader.scrollTo("end", anchor: .bottom) }
          Button("to end") { reader.scrollTo("end", anchor: .bottom) }
          Button("to 5") { reader.scrollTo("the line 5", anchor: .top) }
        }
        .padding(8).background(Color.yellow)
      }
    }
    .toolbar { ToolbarItemGroup(placement: .keyboard) { Button("done") { isTyping = false } } }
  }
}
struct Bottom: View {
  let ignores: Bool
  @State private var text = ""
  @FocusState private var isTyping: Bool
  var body: some View {
    VStack {
      Text("at top"); Button("leave") { isTyping = false }; Spacer(); TextField("low field", text: $text).focused($isTyping).background(Color.green)
    }
    .ignoresSafeArea(ignores ? .keyboard : [], edges: .bottom)
  }
}
struct Long: View {
  @State private var texts = [String](repeating: "", count: 30)
  var body: some View { Form { ForEach(0 ..< 30, id: \.self) { i in TextField("field \(i)", text: $texts[i]) } } }
}
struct Scopes: View {
  @State private var text = ""
  @State private var scope = Kind.all
  enum Kind: String, CaseIterable, Identifiable { case all, old, new; var id: Self { self } }
  var body: some View {
    NavigationStack {
      List { Text("scope \(scope.rawValue)") }.navigationTitle("Kinds")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always)).searchScopes($scope) { ForEach(Kind.allCases) { Text("kind " + $0.rawValue) } }
    }
  }
}

// Files, commands of the older kind, and controls that leave while they are used.
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

struct Files: View {
  enum Asks: String, CaseIterable { case value, drawing, both, bring }
  @State private var asks: Asks?
  @State private var done = "nothing"
  @Environment(\.requestReview) private var review
  private var note: Note { var n = Note(); n.text = "a note"; return n }
  private var drawing: Drawing { let d = Drawing(); d.lines = [1, 2]; return d }
  var body: some View {
    VStack(spacing: 14) {
      Text("done \(done)")
      ForEach(Asks.allCases, id: \.self) { a in Button("ask \(a.rawValue)") { asks = a } }
      Button("review") { review(); done = "review" }
    }
    .background { Color.clear.fileExporter(isPresented: on(.value), document: note, contentType: .plainText, defaultFilename: "note") { tell("value", $0) } }
    .background { Color.clear.fileExporter(isPresented: on(.drawing), document: drawing, contentTypes: [.json], defaultFilename: "drawing") { tell("drawing", $0) } onCancellation: { done = "cancelled" } }
    .background { Color.clear.fileExporter(isPresented: on(.both), documents: [drawing, drawing], contentType: .json) { if case .success(let u) = $0 { done = "both \(u.count)" } } }
    .background {
      Color.clear.fileImporter(isPresented: on(.bring), allowedContentTypes: [.json]) {
        if case .success(let u) = $0 { let f = u.startAccessingSecurityScopedResource(); done = "brought \((try? String(contentsOf: u, encoding: .utf8)) ?? "nothing")"; if f { u.stopAccessingSecurityScopedResource() } }
      }.fileDialogDefaultDirectory(offered)
    }
  }
  /// A folder that the picker shows only because the app names it, with one file in it.
  private var offered: URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("offered")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    try? Data("offered".utf8).write(to: u.appendingPathComponent("elsewhere.json"))
    return u
  }
  private func on(_ a: Asks) -> Binding<Bool> { Binding(get: { asks == a }, set: { if !$0 && asks == a { asks = nil } }) }
  private func tell(_ what: String, _ r: Result<URL, any Error>) { switch r { case .success(let u): done = "\(what) \(u.lastPathComponent)"; case .failure: done = "\(what) failed" } }
}

struct Providers: View {
  @State private var words = "first"
  @State private var last = "nothing"
  @FocusState private var isOn: Bool
  @State private var dropped = "nothing"
  var body: some View {
    VStack(spacing: 20) {
      Text("words \(words)")
      Text("last \(last)")
      Box().focusable(true, interactions: .edit).focused($isOn)
        .onCopyCommand { [NSItemProvider(object: words as NSString)] }
        .onCutCommand { let p = NSItemProvider(object: words as NSString); words = ""; return [p] }
        .onPasteCommand(of: [.utf8PlainText]) { all in
          for p in all { _ = p.loadObject(ofClass: String.self) { s, _ in if let s { Task { @MainActor in words += "+" + s } } } }
        }
        .onExitCommand { last = "exit" }
        .onKeyPress(keys: [.home, .end]) { last = $0.key == .home ? "home" : "end"; return .handled }
      Text("carry").padding().background(.yellow).itemProvider { NSItemProvider(object: "carried" as NSString) }
      Text("dropped \(dropped)").padding(30).background(.green).dropDestination(for: String.self) { s, _ in dropped = s.joined(); return true }
    }
  }
}

/// Whatever is in use here is taken out when check.py says so.
struct Leaving: View {
  static let leave = Notification.Name("leave")
  enum Kind: String, CaseIterable { case menu, picker, dates, field, search, alert, dialog, sheet, popover, list, hold }
  @State private var kind: Kind?
  @State private var rounds = 0
  var body: some View {
    VStack(spacing: 6) {
      Text("rounds \(rounds)")
      ForEach(Kind.allCases, id: \.self) { k in
        Button("with \(k.rawValue)") { kind = k }
      }
      if let kind { Used(kind: kind) }
      Spacer()
    }
    .onReceive(NotificationCenter.default.publisher(for: Self.leave)) { _ in kind = nil; rounds += 1 }
  }
}
struct Used: View {
  let kind: Leaving.Kind
  @State private var text = "in use"
  @State private var choice = 1
  @State private var day = Date()
  @State private var isOn = false
  @FocusState private var isTyping: Bool
  var body: some View {
    Group {
      switch kind {
      case .menu: Menu("the menu") { Button("one") {}; Menu("more") { Button("two") {} } }
      case .picker: Picker("the picker", selection: $choice) { ForEach(0 ..< 3) { Text("choice \($0)") } }.pickerStyle(.wheel)
      case .dates: DatePicker("the day", selection: $day)
      case .field: NavigationStack { TextField("the field", text: $text).focused($isTyping).onAppear { isTyping = true }.toolbar { ToolbarItemGroup(placement: .keyboard) { Button("over") {} } } }
      case .search: NavigationStack { Text("page").searchable(text: $text, isPresented: $isOn).toolbar { Button("tool") {} } }
      case .alert: Text("page").alert("an alert", isPresented: $isOn) { TextField("in it", text: $text); Button("fine") {} }
      case .dialog: Text("page").confirmationDialog("a dialog", isPresented: $isOn, titleVisibility: .visible) { Button("fine") {} }
      case .sheet: Text("page").sheet(isPresented: $isOn) { NavigationStack { List { TextField("in it", text: $text) }.navigationTitle("a sheet") } }
      case .popover: Text("page").popover(isPresented: $isOn) { Text("a popover").presentationCompactAdaptation(.popover) }
      case .list: List { ForEach(0 ..< 30) { i in Text("line \(i)").swipeActions { Button("act") {} }.contextMenu { Button("held") {} } } }.refreshable {}
      case .hold: Text("held").contextMenu { Button("in it") {} } preview: { Text("a preview") }
      }
    }
    .onAppear { isOn = true }
  }
}

// The documented API before iOS 18 that few apps use: commands and keys for the view that has the focus, rotors, charts, documents.
import Accessibility
import SwiftUI
import UniformTypeIdentifiers

/// Which app this launch is: DocumentGroup is a scene, and only the first one of an app has a window here.
@main enum Main {
  static func main() {
    switch UserDefaults.standard.string(forKey: "documents") {
    case "values": NotesApp.main()
    case "references": DrawingsApp.main()
    case "viewed": ViewerApp.main()
    case "drafts": DraftsApp.main()
    default: CheckUIMoreApp.main()
    }
  }
}
struct Documents: View {
  @AppStorage("documents") private var kind = ""
  var body: some View { VStack { Text("documents " + kind); Button("values") { kind = "values" }; Button("references") { kind = "references" }; Button("viewed") { kind = "viewed" }; Button("drafts") { kind = "drafts" }; Button("spoil") { spoil() } } }
  /// A file that no document can be read from.
  private func spoil() { try? Data("no lines".utf8).write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Broken.json")); kind = "references" }
}
struct Leaves: View { @AppStorage("documents") private var kind = ""; var body: some View { Button("leave") { kind = "" }; Text(kind.isEmpty ? "left" : "stays") } }

struct Note: FileDocument {
  static let readableContentTypes = [UTType.plainText]
  var text = ""
  init() {}
  init(configuration: ReadConfiguration) throws {
    guard let d = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
    text = String(decoding: d, as: UTF8.self)
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
struct NotesApp: App {
  var body: some Scene {
    DocumentGroup(newDocument: Note()) { f in Editor(text: f.$document.text, isEditable: f.isEditable) }
      .commands { Jumps() }.commandsReplaced { CommandMenu("Others") { if #available(iOS 17, *) { Ten() } } }
  }
}
struct Ten: View { @AppStorage("jumps") private var jumps = 0; var body: some View { Button("Ten") { jumps += 10 }.keyboardShortcut("t") } }
struct ViewerApp: App {
  var body: some Scene { DocumentGroup(viewing: Note.self) { f in Editor(text: f.$document.text, isEditable: f.isEditable) }.commands { Jumps() }.commandsRemoved() }
}
struct Editor: View {
  @Binding var text: String
  let isEditable: Bool
  @AppStorage("jumps") private var jumps = 0
  @Environment(\.undoManager) private var undo
  @Environment(\.documentConfiguration) private var configuration
  var body: some View {
    VStack(spacing: 12) {
      Text("text <\(text)>")
      Text("file \(configuration?.fileURL?.lastPathComponent ?? "none") \(isEditable ? "editable" : "read only")")
      Text("jumps \(jumps)")
      Button("add") { text += "a" }
      Button("undo") { undo?.undo() }
      Button("redo") { undo?.redo() }
      Leaves()
    }
  }
}
final class Drawing: ReferenceFileDocument, @unchecked Sendable {
  static let readableContentTypes = [UTType.json]
  @Published var lines: [Int] = []
  init() {}
  init(configuration: ReadConfiguration) throws { lines = try JSONDecoder().decode([Int].self, from: configuration.file.regularFileContents ?? Data()) }
  func snapshot(contentType: UTType) throws -> [Int] { lines }
  func fileWrapper(snapshot: [Int], configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: try JSONEncoder().encode(snapshot)) }
  func draw(_ undo: UndoManager?) {
    lines.append(lines.count)
    undo?.registerUndo(withTarget: self) { $0.lines.removeLast() }
  }
}
struct DrawingsApp: App {
  var body: some Scene { DocumentGroup(newDocument: { Drawing() }) { f in Sketch(drawing: f.document) } }
}
struct Sketch: View {
  @ObservedObject var drawing: Drawing
  @State private var isLate = false
  @Environment(\.undoManager) private var undo
  var body: some View {
    VStack { Text("lines \(drawing.lines.count)"); Button("draw") { drawing.draw(undo) }; Button(isLate ? "waits" : "draw later") { isLate = true }; Leaves() }
      .onDisappear { if isLate { drawing.draw(undo) } }
  }
}

/// What a page writes to its document only when it goes, and a document that cannot be saved.
struct Draft: FileDocument {
  static let readableContentTypes = [UTType.commaSeparatedText]
  /// How many saves fail from now on.
  nonisolated(unsafe) static var failures = 0
  var text = "", count = 0
  init() {}
  init(configuration: ReadConfiguration) throws {
    let all = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self).split(separator: "|", omittingEmptySubsequences: false)
    guard all.count == 2, let n = Int(all[1]) else { throw CocoaError(.fileReadCorruptFile) }
    text = String(all[0]); count = n
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    if Self.failures > 0 { Self.failures -= 1; throw CocoaError(.fileWriteOutOfSpace) }
    return FileWrapper(regularFileWithContents: Data("\(text)|\(count)".utf8))
  }
}
struct DraftsApp: App { var body: some Scene { DocumentGroup(newDocument: Draft()) { f in DraftEditor(document: f.$document, file: f.fileURL) } } }
struct DraftEditor: View {
  @Binding var document: Draft
  let file: URL?
  @State private var draft = ""
  @State private var saves = "saves work"
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(spacing: 12) {
      Text("\(file?.lastPathComponent ?? "none") <\(document.text)> \(document.count)")
      Text("draft <\(draft)>")
      Text(saves)
      TextField("Count", value: $document.count, format: .number).textFieldStyle(.roundedBorder).frame(width: 200)
      Button("more") { draft += "d" }
      Button("write") { document.text = draft }
      Button("done") { dismiss() }
      Button("where") { if let file { fputs("others are in \(file.deletingLastPathComponent().absoluteString)\n", stderr) } }
      Button("fail once") { Draft.failures = 1; saves = "the next save fails" }
      Button("fail always") { Draft.failures = .max; saves = "saves fail" }
      Button("mend") { Draft.failures = 0; saves = "saves work" }
      Leaves()
    }
    .onAppear { draft = document.text }.onDisappear { if draft != document.text { document.text = draft } }
  }
}

// MARK: The focus and what comes to it

/// The app's own type, with a state: Cmd+J counts.
struct Jumps: Commands {
  @AppStorage("jumps") private var jumps = 0
  var body: some Commands {
    CommandMenu("Jumps") { Button("Jump") { jumps += 1 }.keyboardShortcut("j") }
    CommandGroup(after: .help) { Button("Back") { jumps -= 1 }.keyboardShortcut("b") }
  }
}
struct Focused: View {
  @State private var items = ["one", "two"]
  @State private var word = ""
  @State private var last = "nothing"
  @AppStorage("jumps") private var jumps = 0
  @FocusState private var isOn: Bool
  var body: some View {
    VStack(spacing: 14) {
      Text("items <\(items.joined(separator: ","))>")
      Text("last \(last)")
      Text("jumps \(jumps)")
      Text(isOn ? "box on" : "box off")
      Button("focus") { isOn = true }
      Box().focusable().focused($isOn)
        .copyable(items)
        .cuttable(for: String.self) { defer { items = [] }; return items }
        .pasteDestination(for: String.self) { items += $0 } validator: { $0.filter { $0 != "two" } }
        .onKeyPress(.space) { last = "space"; return .handled }
        .onKeyPress(characters: .decimalDigits, phases: [.down, .up]) { last = "digit \($0.characters) \($0.phase == .up ? "up" : "down")"; return .handled }
        .onMoveCommand { last = "move \($0)" }
        .onDeleteCommand { last = "delete" }
        .onCommand(#selector(UIResponder.selectAll(_:))) { last = "all" }
      TextField("word", text: $word).textFieldStyle(.roundedBorder)
        .onKeyPress("x") { last = "no x"; return .handled }
    }
    .padding().onAppear { jumps = 0 }
  }
}
/// Fields in a view with commands, and fields that are said to be focusable.
struct Typing: View {
  @State private var word = ""
  @State private var note = ""
  @State private var name = ""
  @State private var inner = ""
  @State private var first = ""
  @State private var second = ""
  @State private var last = "nothing"
  @FocusState private var named: Bool
  @FocusState private var card: Bool
  @FocusState private var both: Bool
  var body: some View {
    VStack(spacing: 14) {
      VStack {
        TextField("word", text: $word)
        TextEditor(text: $note).frame(height: 60)
      }
      .onMoveCommand { last = "move \($0)" }.onDeleteCommand { last = "delete" }.onExitCommand { last = "exit" }
      Text("last \(last)")
      Text("typed <\(word)> <\(note)>")
      TextField("name", text: $name).padding(4).focusable().focused($named)
      VStack { Text("a card"); TextField("inner", text: $inner) }.focusable().focused($card)
      VStack { TextField("first", text: $first); TextField("second", text: $second) }.focused($both)
      Text("\(named ? "name on" : "name off"), \(card ? "card on" : "card off"), \(both ? "both on" : "both off")")
      Text("name <\(name)> inner <\(inner)> second <\(second)>")
      HStack { Button("to name") { named = true }; Button("to card") { card = true }; Button("no focus") { named = false; card = false; both = false } }
    }
    .textFieldStyle(.roundedBorder).padding()
  }
}
struct Box: View { @Environment(\.isFocused) private var isFocused; var body: some View { Text(isFocused ? "focused" : "waits").padding().border(isFocused ? .blue : .gray) } }

struct Scoped: View {
  @Namespace private var scope
  @Environment(\.resetFocus) private var reset
  @State private var a = ""
  @State private var b = ""
  @FocusState private var field: String?
  var body: some View {
    VStack(spacing: 14) {
      Text("in \(field ?? "none")")
      TextField("first", text: $a).focused($field, equals: "first")
      TextField("second", text: $b).focused($field, equals: "second").prefersDefaultFocus(in: scope)
      Button("to first") { field = "first" }
      Button("reset") { reset(in: scope) }
    }
    .padding().focusSection().focusScope(scope)
  }
}

// MARK: Without seeing

struct Sales: AXChartDescriptorRepresentable {
  let values: [Double]
  func makeChartDescriptor() -> AXChartDescriptor {
    AXChartDescriptor(title: "Sales", summary: nil, xAxis: AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: ["May", "June"]),
                      yAxis: AXNumericDataAxisDescriptor(title: "Units", range: 0...100, gridlinePositions: [50]) { "\(Int($0)) units" }, series: [])
  }
  func updateChartDescriptor(_ d: AXChartDescriptor) {
    d.series = [AXDataSeriesDescriptor(name: "2024", isContinuous: false, dataPoints: zip(["May", "June"], values).map { AXDataPoint(x: $0, y: $1) })]
  }
}
struct Marks: AccessibilityRotorContent {
  let names: [String]
  var body: some AccessibilityRotorContent { ForEach(names, id: \.self) { AccessibilityRotorEntry($0, id: $0) } }
}
struct Unseen: View {
  @Namespace private var space
  @State private var values = [10.0, 20]
  @State private var level = 3.0
  @State private var found = "none"
  var body: some View {
    VStack(spacing: 10) {
      Text("found \(found)")
      VStack {
        ForEach(0 ..< 6) { i in Text("row \(i)").id("row \(i)").accessibilityIdentifier("row \(i)") }
        Text("apart").accessibilityRotorEntry(id: 1, in: space).accessibilityIdentifier("apart")
      }
      .accessibilityRotor("Even") { Marks(names: ["row 0", "row 2", "row 9", "row 4"]); AccessibilityRotorEntry("Apart", id: 1, in: space) }
      .accessibilityRotor(.headings, entries: ["row 5"], entryID: \.self, entryLabel: \.self)
      HStack { ForEach(values, id: \.self) { Color.red.frame(width: 20, height: $0) } }.accessibilityIdentifier("chart").accessibilityChartDescriptor(Sales(values: values))
      Text("cat").accessibilityCustomContent("Age", "4").accessibilityCustomContent("Name", "Tom", importance: .high).accessibilityCustomContent("Age", "5")
      Text("*****").accessibilityRepresentation { Slider(value: $level, in: 0...5, step: 1) { Text("Stars") } }
      Button("forward") { step(.next, "Even") }
      Button("backward") { step(.previous, "Even") }
      Button("heading") { step(.next, "") }
      Button("grow") { values = [30, 40] }
      Button("tell") {
        for c in all().compactMap({ ($0 as? AXChart)?.accessibilityChartDescriptor }) { print("chart", c.title ?? "", c.xAxis.title, c.yAxis?.range ?? 0...0, c.yAxis?.valueDescriptionProvider(7) ?? "", c.series.first?.dataPoints.map { "\($0.xValue.category ?? "") \($0.yValue?.number ?? 0)" } ?? []) }
        let contents = all().compactMap { ($0 as? AXCustomContentProvider)?.accessibilityCustomContent }.max { $0.count < $1.count } ?? []
        print("content", contents.map { "\($0.label)=\($0.value)\($0.importance == .high ? "!" : "")" }.joined(separator: " "))
        if let s = all().first(where: { $0.isAccessibilityElement && $0.accessibilityTraits.contains(.adjustable) && !($0 is UIControl) }) { print("stands", s.accessibilityLabel ?? "", s.accessibilityValue ?? "") }
      }
    }
  }
  @State private var at: UIView?
  private func step(_ to: UIAccessibilityCustomRotor.Direction, _ name: String) {
    guard let r = all().flatMap({ $0.accessibilityCustomRotors ?? [] }).first(where: { $0.name == name && (name != "" || $0.systemRotorType == .heading) }) else { found = "no rotor"; return }
    let p = UIAccessibilityCustomRotorSearchPredicate()
    p.searchDirection = to; p.currentItem.targetElement = at
    let v = r.itemSearchBlock(p)?.targetElement as? UIView
    at = v ?? at
    func texts(_ v: UIView) -> [String] { ((v as? UILabel)?.text).map { [$0] } ?? v.subviews.flatMap(texts) }
    found = v.map { texts($0).joined() } ?? "nothing"
  }
  private func all() -> [UIView] {
    func go(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(go) }
    return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first.map(go) ?? []
  }
}
struct Values: View {
  @Environment(\.searchSuggestionsPlacement) private var placement
  @Environment(\.springLoadingBehavior) private var spring
  @Environment(\.sidebarRowSize) private var size
  @Environment(\.navigationLinkIndicatorVisibility) private var arrow
  @Environment(\.fontResolutionContext) private var context
  var body: some View { Text("values \(placement == .content) \(spring == .disabled) \(size == .medium) \(arrow == .hidden) \(context == context)") }
}

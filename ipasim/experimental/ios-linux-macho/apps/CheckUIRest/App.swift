// What came to SwiftUI late or was left for last: an editor of an AttributedString, an exporter of items, events of all fingers, elements that
// nobody sees, and documents that are stores of SwiftData. Drags, work in the background and hosted scenes are in Sessions.swift.
import AppIntents
import AuthenticationServices
import CoreTransferable
import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@main enum Start {
  /// A DocumentGroup is the first scene of its app, so it is a launch of its own; and so is a scene that its delegate brings.
  static func main() {
    switch UserDefaults.standard.string(forKey: "documents") {
    case "edit": Shelves.main()
    case "view": Viewer.main()
    case "view new": NewViewer.main()
    case "edit new": NewShelves.main()
    case "hosted": Hosted.main()
    default: Pages.main()
    }
  }
}
struct Pages: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }  // check.py waits for lines
  var body: some Scene {
    WindowGroup {
      TabView {
        Tab("Editor", systemImage: "pencil") { EditorPage() }
        Tab("Other", systemImage: "star") { OtherPage() }
        Tab("Drags", systemImage: "leaf") { DragsPage() }
        Tab("Work", systemImage: "house") { WorkPage() }
      }
    }
    .works()
  }
}

// MARK: What intents show

@MainActor final class Likes {
  static let shared = Likes()
  var count = 0, slow = false
  var older: CheckedContinuation<Void, Never>?

  func snapshot() async -> Int {
    let n = count
    if slow {
      slow = false
      await withCheckedContinuation { done in
        older = done
        count = 41
        LikesView.reload()
      }
    }
    return n
  }
}
struct ShowText: AppIntent {
  static let title: LocalizedStringResource = "Show Text"
  func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog & ShowsSnippetView {
    .result(value: 3, dialog: IntentDialog(full: "Said without a view.", supporting: "Said beside it."), view: Text("Some example text.").font(.title))
  }
}
struct ShowTwo: AppIntent {
  static let title: LocalizedStringResource = "Show Two"
  func perform() async throws -> some IntentResult & ShowsSnippetView {
    try await requestConfirmation(result: .result(dialog: "Two of them?") { Text("what it will be") }, confirmationActionName: .go)
    return .result { Text("one view"); Text("another view") }
  }
}
struct Like: AppIntent {
  static let title: LocalizedStringResource = "Like"
  func perform() async throws -> some IntentResult { await MainActor.run { Likes.shared.count += 1 }; return .result() }
}
struct LikesCard: View {
  let of: String, count: Int
  var body: some View {
    VStack {
      Text("\(of) has \(count) likes")
      Button("Like it", intent: Like())
      Button("Tell", intent: ShowText())
      Button("Later") { Likes.shared.count = 40; LikesView.reload() }
      if Likes.shared.older != nil {
        Button("Finish older reload") {
          Likes.shared.older?.resume()
          Likes.shared.older = nil
        }
      } else {
        Button("Twice") {
          Likes.shared.slow = true
          Task {
            // Await the work reload() dispatches, including the decision whether to replace the card.
            await _ApxIntents.again(String(reflecting: LikesView.self))
            print("Older reload finished")
          }
        }
      }
    }
  }
}
struct LikesView: SnippetIntent {
  static let title: LocalizedStringResource = "Likes"
  @Parameter(title: "Of") var of: String
  init() {}
  init(of: String) { self.of = of }
  func perform() async throws -> some IntentResult & ShowsSnippetView {
    let n = await Likes.shared.snapshot()
    return .result(view: LikesCard(of: of, count: n))
  }
}
struct ShowLikes: AppIntent {
  static let title: LocalizedStringResource = "Show Likes"
  func perform() async throws -> some IntentResult & ShowsSnippetIntent & ProvidesDialog { .result(dialog: "Its likes.", snippetIntent: LikesView(of: "Dune")) }
}
struct OnlySays: AppIntent {
  static let title: LocalizedStringResource = "Only Says"
  func perform() async throws -> some IntentResult & ShowsSnippetIntent & ProvidesDialog { .result(dialog: "Nothing to see.", snippetIntent: EmptySnippetIntent()) }
}
struct LikeLater: AppIntent {
  static let title: LocalizedStringResource = "Like Later"
  func perform() async throws -> some IntentResult { await MainActor.run { Likes.shared.count = 40 }; LikesView.reload(); return .result() }
}

// MARK: The editor

struct MarkKey: AttributedStringKey { typealias Value = Bool; static let name = "dev.apksim.mark" }
struct RestScope: AttributeScope {
  let foregroundColor: AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
  let font: AttributeScopes.SwiftUIAttributes.FontAttribute
  let mark: MarkKey
}
/// What is marked is red, and nothing else has a colour.
struct MarksAreRed: AttributedTextValueConstraint {
  typealias Scope = RestScope
  typealias AttributeKey = AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
  func constrain(_ container: inout Attributes) { container.foregroundColor = container.mark == true ? .red : nil }
}
struct Rules: AttributedTextFormattingDefinition {
  typealias Scope = RestScope
  var body: some AttributedTextFormattingDefinition<RestScope> {
    MarksAreRed()
    AttributedTextFormatting.ValueConstraint(for: \.font, values: [nil, .body.bold()], default: nil)
  }
}
struct EditorPage: View {
  @State private var text = AttributedString("Hello world")
  @State private var selection = AttributedTextSelection()
  @State private var rules = false
  /// Each run: b(old), m(arked), r(ed), u(nderlined), and its letters.
  private var told: String {
    text.runs.map { r in
      let f = (r.font != nil ? "b" : "") + (r[MarkKey.self] == true ? "m" : "") + (r.foregroundColor == .red ? "r" : "") + (r[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] != nil ? "u" : "")
      return "\(f)<\(String(text[r.range].characters))>"
    }.joined()
  }
  private var place: String {
    func n(_ i: AttributedString.Index) -> Int { text.characters.distance(from: text.startIndex, to: i) }
    switch selection.indices(in: text) {
    case .insertionPoint(let i): return "at \(n(i))"
    case .ranges(let r): return "from " + r.ranges.map { "\(n($0.lowerBound)) to \(n($0.upperBound))" }.joined(separator: ", ")
    }
  }
  private func select(_ word: String) { if let r = text.range(of: word) { selection = AttributedTextSelection(range: r) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if rules { editor.attributedTextFormattingDefinition(Rules()) } else { editor }
      Text("text \(told)")
      Text(place)
      HStack(spacing: 14) {
        Button("Bold") { text.transformAttributes(in: &selection) { $0.font = $0.font == nil ? .body.bold() : nil } }
        Button("Mark") { text.transformAttributes(in: &selection) { $0[MarkKey.self] = true } }
        Button("Underline") { text.transformAttributes(in: &selection) { $0[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = .single } }
        Button("Swap") { text.replaceSelection(&selection, withCharacters: "there") }
      }
      HStack(spacing: 14) {
        Button("Select world") { select("world") }
        Button("Select all") { selection = AttributedTextSelection(range: text.startIndex..<text.endIndex) }
        Button("End") { selection = AttributedTextSelection(insertionPoint: text.endIndex) }
        Button("Rules") { rules.toggle() }
      }
      Spacer()
    }.padding()
  }
  @State private var finds = false
  private var editor: some View {
    VStack {
      TextEditor(text: $text, selection: $selection).frame(height: 120).border(.gray).findNavigator(isPresented: $finds)
      HStack { Button("Find it") { finds.toggle() }; Text(finds ? "finding" : "not finding"); Place().findDisabled(); Place().replaceDisabled().findNavigator(isPresented: $finds) }
    }
  }
  struct Place: View {
    @Environment(\.findContext) var context
    var body: some View { Text(context.map { "\($0.supportsReplace) \($0.isPresented?.wrappedValue ?? false)" } ?? "no find") }
  }
}

// MARK: The others

struct Card: Transferable, Codable {
  var name: String
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .html) { _ in Data("for this app only".utf8) }.visibility(.ownProcess)
    DataRepresentation(exportedContentType: .plainText) { c in
      if c.name == "bad" { throw CocoaError(.fileWriteUnknown) }
      return Data("card of \(c.name)".utf8)
    }.suggestedFileName { $0.name }.exportingCondition { !$0.name.hasPrefix("only") }.exportingCondition { $0.name != "only" }
    CodableRepresentation(contentType: .json)
  }
}
/// Only a file can stand for it.
struct Sheet: Transferable {
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .utf8PlainText) { _ in Data("for this app only".utf8) }.visibility(.ownProcess)
    DataRepresentation(exportedContentType: .pdf) { _ in Data([1]) }.suggestedFileName("12/25")
  }
}
struct OtherPage: View {
  @State private var one = false
  @State private var many = false
  @State private var asJSON = false
  @State private var bad = false
  @State private var none = false
  @State private var twins = false
  @State private var other = false
  @State private var done = "nothing"
  @State private var fingers = "no fingers"
  @State private var most = 0
  @State private var pressed = "no bar"
  @Environment(\.authorizationController) private var authorization
  private func tell(_ r: Result<URL, any Error>) {
    switch r {
    case .success(let u): done = "wrote \(u.lastPathComponent): \((try? String(contentsOf: u, encoding: .utf8)) ?? "?")"
    case .failure(let e): done = "failed \((e as NSError).code)"
    }
  }
  var body: some View {
    VStack(spacing: 14) {
      Text(done)
      Button("Export card") { one = true }.fileExporter(isPresented: $one, item: Card(name: "ann"), onCompletion: tell) { done = "cancelled" }
      Button("Export as JSON") { asJSON = true }.fileExporter(isPresented: $asJSON, item: Card(name: "bob"), contentTypes: [.png, .json], defaultFilename: "own", onCompletion: tell)
      Button("Export another") { other = true }.fileExporter(isPresented: $other, item: Card(name: "only json"), onCompletion: tell)
      Button("Export cards") { many = true }.fileExporter(isPresented: $many, items: [Card(name: "cy"), Card(name: "di")]) { if case .success(let u) = $0 { done = "wrote \(u.count)" } }
      HStack(spacing: 14) {
        Button("Export twins") { twins = true }.fileExporter(isPresented: $twins, items: ["photo.txt", "photo.txt", "12/25", "Dr. No", ".."].map(Card.init)) {
          switch $0 { case .success(let u): done = "wrote " + u.map(\.lastPathComponent).joined(separator: ", "); case .failure(let e): done = "\(e)" }
        }
        ShareLink(items: [Sheet(), Sheet()], preview: { _ in SharePreview("sheet") }) { Text("Share twins") }
        Button("AutoFill") {
          Task {  // as a page does that offers passkeys above the keyboard until the user asks for the sheet
            let waiting = Task { try await authorization.performAutoFillAssistedRequest(ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com").createCredentialAssertionRequest(challenge: Data([1]))) }
            try? await Task.sleep(nanoseconds: 200_000_000)
            waiting.cancel()
            if case .failure(let e) = await waiting.result { done = "autofill \((e as? ASAuthorizationError)?.code == .canceled ? "cancelled" : "\(e)")" }
          }
        }
      }
      Button("Export bad") { bad = true }.fileExporter(isPresented: $bad, item: Card(name: "bad"), onCompletion: tell)
      Button("Export nothing") { none = true; done = "none" }.fileExporter(isPresented: $none, item: nil as Card?, onCompletion: tell)
      Text(fingers)
      Color.yellow.frame(width: 300, height: 140)
        .gesture(SpatialEventGesture().onChanged { all in
          most = max(most, all.count)
          let f = all.first!
          fingers = "\(all.count) down at \(Int(f.location.x)),\(Int(f.location.y))"
        }.onEnded { all in fingers = "\(all.count) \(all.allSatisfy { $0.phase == .ended } ? "ended" : "?"), most \(most)" })
      Canvas { c, size in for i in 0..<3 { c.fill(Path(CGRect(x: Double(i) * 100, y: 0, width: 80, height: size.height)), with: .color(.blue)) } }
        .frame(width: 300, height: 60)
        .accessibilityChildren {
          HStack(spacing: 20) { ForEach(0..<3) { i in Rectangle().frame(width: 80).accessibilityLabel("bar \(i)").accessibilityAction { pressed = "bar \(i) pressed" } } }
        }
      Text(pressed)
      Button("Passkey") {
        Task {
          let p = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com")
          do {
            guard case .passkeyRegistration(let new) = try await authorization.performRequest(p.createCredentialRegistrationRequest(challenge: Data([1, 2]), name: "ann", userID: Data("7".utf8))),
                  case .passkeyAssertion(let old) = try await authorization.performRequests([p.createCredentialAssertionRequest(challenge: Data([3]))]) else { return }
            done = "signed in \(new.credentialID == old.credentialID) \(String(decoding: old.userID, as: UTF8.self))"
            _ = try await authorization.performRequest(p.createCredentialAssertionRequest(challenge: Data([3])))
          } catch { done += (error as? ASAuthorizationError)?.code == .canceled ? ", then cancelled" : "\(error)" }
        }
      }
      Button("Be documents") { UserDefaults.standard.set("edit", forKey: "documents"); done = "documents next" }
    }
  }
}

// MARK: Documents of SwiftData

extension UTType { static var shelf: UTType { UTType(exportedAs: "dev.apksim.shelf") } }
struct Shelves: App {
  var body: some Scene {
    DocumentGroup(editing: Item.self, contentType: .shelf) { ShelfPage(look: Look.shared.number) } prepareDocument: { $0.insert(Item("first")) }
  }
}
/// Something of the app's that the editor's closure reads.
@MainActor final class Look: Observable {
  static let shared = Look()
  private let registrar = ObservationRegistrar()
  private var value = 0
  var number: Int {
    get { registrar.access(self, keyPath: \.number); return value }
    set { registrar.withMutation(of: self, keyPath: \.number) { value = newValue } }
  }
}
struct Viewer: App {
  var body: some Scene { DocumentGroup(viewing: Item.self, contentType: .shelf) { ShelfPage() } }
}
struct NewShelves: App {
  var body: some Scene { DocumentGroup(editing: .shelf, migrationPlan: Plan.self) { NewShelfPage() } }
}
struct NewViewer: App {
  var body: some Scene { DocumentGroup(viewing: .shelf, migrationPlan: Plan.self) { NewShelfPage() } }
}
/// What the app is with its next launch.
struct NextButton: View {
  let next: String
  init(_ s: String) { next = s }
  var body: some View { Button("next \(next)") { UserDefaults.standard.set(next, forKey: "documents") } }
}
struct ShelfPage: View {
  let look: Int
  @State private var picked: Item?
  init(look: Int = 0) { self.look = look }
  @Environment(\.modelContext) private var context
  private var _items: Query<Item, [Item]> = Query(sort: \Item.title)
  var body: some View {
    VStack(spacing: 12) {
      Text("look \(look)")
      Text("items " + _items.wrappedValue.map(\.title).joined(separator: " "))
      Button("add") { context.insert(Item("more\(_items.wrappedValue.count)")) }
      // A page above the document's, which is covered and still open
      if let first = _items.wrappedValue.first { NavigationLink("look inside") { ItemPage(item: first) }.simultaneousGesture(TapGesture().onEnded { picked = first }) }
      if let picked { Button("ask") { picked.title += "?" } }
      NextButton("view"); NextButton("view new"); NextButton("edit new")
    }
  }
}
struct ItemPage: View {
  let item: Item
  @Environment(\.modelContext) private var context
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(spacing: 12) {
      Text("inside \(item.title)")
      Button("rename") { item.title += "!" }
      Button("restyle") { Look.shared.number += 1 }
      Text(item.modelContext === context ? "one context" : "another context")
      Button("done") { dismiss() }
    }
  }
}
struct NewShelfPage: View {
  private var _items: Query<V2.Item, [V2.Item]> = Query(sort: \V2.Item.title)
  var body: some View {
    VStack(spacing: 12) {
      Text("new " + _items.wrappedValue.map { "\($0.title)/\($0.shout)" }.joined(separator: " "))
      Button("shout") { _items.wrappedValue.first?.shout += "!" }
      NextButton("view new"); NextButton("edit new")
    }
  }
}
enum V1: VersionedSchema {
  static let versionIdentifier = Schema.Version(1, 0, 0)
  static var models: [any PersistentModel.Type] { [Item.self] }
}
enum V2: VersionedSchema {
  static let versionIdentifier = Schema.Version(2, 0, 0)
  static var models: [any PersistentModel.Type] { [Item.self] }
  final class Item: PersistentModel {
    private let registrar = ObservationRegistrar()
    private var backing: any BackingData<Item>
    var persistentBackingData: any BackingData<Item> { get { backing } set { backing = newValue } }
    static var schemaMetadata: [Schema.PropertyMetadata] { [.init(name: "title", keypath: \Item.title), .init(name: "shout", keypath: \Item.shout, defaultValue: "")] }
    init(backingData: any BackingData<Item>) { backing = backingData }
    var title: String {
      get { registrar.access(self, keyPath: \.title); return getValue(forKey: \.title) }
      set { registrar.withMutation(of: self, keyPath: \.title) { setValue(forKey: \.title, to: newValue) } }
    }
    var shout: String {
      get { registrar.access(self, keyPath: \.shout); return getValue(forKey: \.shout) }
      set { registrar.withMutation(of: self, keyPath: \.shout) { setValue(forKey: \.shout, to: newValue) } }
    }
  }
}
enum Plan: SchemaMigrationPlan {
  static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self] }
  static var stages: [MigrationStage] {
    [.custom(fromVersion: V1.self, toVersion: V2.self, willMigrate: nil, didMigrate: { context in
      for item in try context.fetch(FetchDescriptor<V2.Item>()) { item.shout = item.title.uppercased() }
      try context.save()
    })]
  }
}
/// As `@Model` writes it.
final class Item: PersistentModel {
  private let registrar = ObservationRegistrar()
  private var backing: any BackingData<Item>
  var persistentBackingData: any BackingData<Item> { get { backing } set { backing = newValue } }
  static var schemaMetadata: [Schema.PropertyMetadata] { [.init(name: "title", keypath: \Item.title)] }
  init(backingData: any BackingData<Item>) { backing = backingData }
  init(_ title: String) { backing = Item.createBackingData(); self.title = title }
  var title: String {
    get { registrar.access(self, keyPath: \.title); return getValue(forKey: \.title) }
    set { registrar.withMutation(of: self, keyPath: \.title) { setValue(forKey: \.title, to: newValue) } }
  }
}

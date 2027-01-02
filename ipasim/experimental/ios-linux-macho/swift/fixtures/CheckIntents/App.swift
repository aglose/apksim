// App Intents that ask, confirm, answer and fail, and controls that use them. The `intent` and `control` commands run them.
import AppIntents
import SwiftUI
import WidgetKit

@MainActor final class Shelf: ObservableObject {
  static let shared = Shelf()
  @Published var lines: [String] = []
  @Published var lamp = false
  @Published var level = 0
}
@MainActor func log(_ s: String) { Shelf.shared.lines.append(s) }

struct Book: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Book"
  static let defaultQuery = BookQuery()
  let id: Int
  let name: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "a book") }
}
struct BookQuery: EntityStringQuery {
  static let all = [Book(id: 1, name: "Emma"), Book(id: 2, name: "Dune"), Book(id: 3, name: "Ulysses")]
  func entities(for identifiers: [Int]) async throws -> [Book] { Self.all.filter { identifiers.contains($0.id) } }
  func suggestedEntities() async throws -> [Book] { Array(Self.all.prefix(2)) }
  func entities(matching string: String) async throws -> [Book] { Self.all.filter { $0.name.lowercased().contains(string.lowercased()) } }
}
enum Speed: String, AppEnum {
  case slow, fast
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Speed"
  static let caseDisplayRepresentations: [Speed: DisplayRepresentation] = [.slow: "Slowly", .fast: "Quickly"]
}
enum Trouble: Error, CustomLocalizedStringResourceConvertible {
  case torn
  var localizedStringResource: LocalizedStringResource { "The book is torn." }
}

struct ReadBook: AppIntent {
  static let title: LocalizedStringResource = "Read Book"
  @Parameter(title: "Book", requestValueDialog: "Which book?") var book: Book
  @Parameter(title: "Speed", default: .slow) var speed: Speed
  @Parameter(title: "Pages", inclusiveRange: (lowerBound: 1, upperBound: 10)) var pages: Int?
  @Parameter(title: "Note") var note: String?
  static var parameterSummary: some ParameterSummary { Summary("Read \(\.$book)") }
  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    if pages == nil { throw $pages.needsValueError("How many pages?") }
    await log("read \(book.name) \(speed.rawValue) \(pages ?? 0) \(note ?? "-")")
    return .result(value: "\(book.id)", dialog: "You read \(pages ?? 0) pages of \(book.name).")
  }
}
struct Burn: AppIntent {
  static let title: LocalizedStringResource = "Burn Book"
  @Parameter(title: "Book") var book: Book
  func perform() async throws -> some IntentResult & OpensIntent {
    try await requestConfirmation(result: .result(dialog: "Burn \(book.name)?"), confirmationActionName: .go)
    let why = try await $why.requestValue("Why?")
    await log("burnt \(book.name): \(why)")
    return .result(opensIntent: Sweep())
  }
  @Parameter(title: "Reason") var why: String?
}
struct Sweep: AppIntent {
  static let title: LocalizedStringResource = "Sweep"
  func perform() async throws -> some IntentResult {
    await log("swept")
    return .result()
  }
}
struct Tear: AppIntent {
  static let title: LocalizedStringResource = "Tear Book"
  func perform() async throws -> some IntentResult {
    if BookQuery.all.count > 1 { throw Trouble.torn }
    return .result()
  }
}
struct AddNote: AppIntent {
  static let title: LocalizedStringResource = "Add Note"
  @Parameter(title: "Text") var text: String
  var mark = "none"  // no parameter: it goes with the button all the same
  func perform() async throws -> some IntentResult {
    await log("note \(text) by \(mark)")
    Task { try await Task.sleep(nanoseconds: 100_000_000); await log("kept \(text)") }
    return .result()
  }
  init() {}
  init(mark: String) { self.mark = mark }
}
/// Its body does not run again, so its intent stays the same one.
struct NoteButton: View { var body: some View { Button("Add note", intent: AddNote(mark: "me")) } }
struct SetLamp: SetValueIntent {
  static let title: LocalizedStringResource = "Set Lamp"
  @Parameter(title: "Lamp") var value: Bool
  func perform() async throws -> some IntentResult {
    let on = value
    await MainActor.run { Shelf.shared.lamp = on }
    ControlCenter.shared.reloadControls(ofKind: "lamp")
    return .result()
  }
}
struct Louder: AppIntent {
  static let title: LocalizedStringResource = "Louder"
  func perform() async throws -> some IntentResult {
    await MainActor.run { Shelf.shared.level += 1 }
    return .result()
  }
}

struct LampControl: ControlWidget {
  struct Provider: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { await Shelf.shared.lamp }
  }
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "lamp", provider: Provider()) { isOn in
      ControlWidgetToggle("Lamp", isOn: isOn, action: SetLamp()) { isOn in Label(isOn ? "Shines" : "Dark", systemImage: "lightbulb") }.tint(.orange)
    }
    .displayName("Reading lamp")
  }
}
struct LouderControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "louder") { ControlWidgetButton(action: Louder()) { Label("Louder", systemImage: "speaker") } }
  }
}

/// Named here, as a bundle of widgets would do: a type that nobody names is not in the program.
let controls: [any ControlWidget.Type] = [LampControl.self, LouderControl.self]

@main struct CheckIntents: App {
  init() { precondition(controls.count == 2) }
  @ObservedObject var shelf = Shelf.shared
  var body: some Scene {
    WindowGroup {
      VStack(alignment: .leading, spacing: 12) {
        Button("Louder", intent: Louder())
        Toggle("Lamp", isOn: shelf.lamp, intent: SetLamp())
        NoteButton()
        Text("lamp \(shelf.lamp ? "on" : "off")")
        Text("level \(shelf.level)")
        ForEach(shelf.lines, id: \.self) { Text($0) }
        Spacer()
      }
      .padding()
    }
  }
}

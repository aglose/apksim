// The controls, a page for each kind. Every page shows in texts what its controls have changed.
import SwiftUI

@main struct CheckUIControlsApp: App {
  var body: some Scene { WindowGroup { Pages() } }
}
struct Pages: View {
  @State private var page = "Fields"
  let names = ["Fields", "Focus", "Values", "Choices", "Menus", "Styles", "Dates", "Groups"]
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 4) { ForEach(names, id: \.self) { n in Button(n) { page = n }.font(.caption2) } }
      switch page {
      case "Fields": Fields()
      case "Focus": Focuses()
      case "Values": Values()
      case "Choices": Choices()
      case "Menus": Menus()
      case "Styles": Styles()
      case "Dates": Dates()
      default: Groups()
      }
      Spacer(minLength: 0)
    }.padding(12)
  }
}

struct Fields: View {
  @State private var name = ""
  @State private var secret = ""
  @State private var note = ""
  @State private var count = 7
  @State private var price: Double? = 2.5
  @State private var log = "none"
  @State private var upper = ""
  @State private var editor = "first line"
  var body: some View {
    VStack(spacing: 8) {
      TextField("Name", text: $name, onEditingChanged: { log = $0 ? "began" : "ended" }, onCommit: { log = "committed" }).textFieldStyle(.roundedBorder)
      SecureField("Secret", text: $secret).textFieldStyle(.roundedBorder).textContentType(.password)
      TextField("Note", text: $note, prompt: Text("Many lines"), axis: .vertical).textFieldStyle(.plain).lineLimit(3).onSubmit { log = "never" }
      TextField("Count", value: $count, format: .number).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
      TextField("Price", value: $price, format: .number).textFieldStyle(.roundedBorder)
      TextField("Upper", text: Binding(get: { upper }, set: { upper = String($0.uppercased().prefix(4)) })).textInputAutocapitalization(.characters).autocorrectionDisabled()
      TextEditor(text: $editor).frame(height: 60)
      Text("name \(name) secret \(secret) count \(count) price \(price ?? -1, specifier: "%.1f")")
      Text("upper \(upper) log \(log) lines \(note.split(separator: "\n", omittingEmptySubsequences: false).count) editor \(editor.count)")
      Button("Clear") { name = ""; note = "" }
      TextField("Off", text: .constant("cannot")).disabled(true)
    }
  }
}

struct Focuses: View {
  enum Field: Hashable { case first, second, third }
  @FocusState private var field: Field?
  @FocusState private var isAlone: Bool
  @State private var a = ""
  @State private var b = ""
  @State private var c = ""
  @State private var d = ""
  @State private var sent = 0
  @State private var shows = false
  var body: some View {
    VStack(spacing: 8) {
      TextField("First", text: $a).focused($field, equals: .first).submitLabel(.next)
      TextField("Second", text: $b).focused($field, equals: .second).submitLabel(.go)
      if shows { TextField("Third", text: $c).focused($field, equals: .third) }
      TextField("Alone", text: $d).focused($isAlone)
      Text("focus \(field.map { "\($0)" } ?? "none") alone \(String(isAlone)) sent \(sent)")
      HStack {
        Button("To second") { field = .second }
        Button("To new") { shows = true; field = .third }
        Button("Alone on") { isAlone = true }
        Button("None") { field = nil; isAlone = false }
      }
    }
    .textFieldStyle(.roundedBorder)
    .onSubmit { if field == .first { field = .second } else { sent += 1 } }
  }
}

struct Values: View {
  @State private var on = false
  @State private var pressed = false
  @State private var level = 0.5
  @State private var steps = 3.0
  @State private var editing = 0
  @State private var amount = 1
  @State private var all = [true, false]
  @State private var progress = 0.25
  @State private var work = { let p = Progress(totalUnitCount: 4); p.completedUnitCount = 1; return p }()
  @Environment(\.isEnabled) private var isEnabled
  var body: some View {
    VStack(spacing: 8) {
      Toggle("Wifi", isOn: $on)
      Toggle("Bold", isOn: $pressed).toggleStyle(.button)
      Toggle("Boxed", isOn: $on).toggleStyle(Boxes())
      Toggle("Off limits", isOn: $on).tint(.purple).disabled(true)
      Text("wifi \(String(on)) bold \(String(pressed))")
      Slider(value: $level) { Text("Level") } minimumValueLabel: { Text("lo") } maximumValueLabel: { Text("hi") } onEditingChanged: { _ in editing += 1 }
      Slider(value: $steps, in: 0...10, step: 2) { Text("Steps") }
      Text("level \(level, specifier: "%.2f") steps \(steps, specifier: "%.0f") edits \(editing)")
      Stepper("Amount \(amount)", value: $amount, in: 0...3)
      HStack(spacing: 20) {
        ProgressView(value: progress) { Text("Loading") } currentValueLabel: { Text("\(Int(progress * 100)) percent") }
        ProgressView(work).progressViewStyle(Around())
      }
      HStack(spacing: 20) { ProgressView(); ProgressView().controlSize(.large); ProgressView("Wait"); ProgressView(value: progress).progressViewStyle(Ring()) }
      Gauge(value: progress) { Text("Speed") } currentValueLabel: { Text("\(Int(progress * 100))") }
      HStack(spacing: 20) {
        Gauge(value: progress) { Text("A") } currentValueLabel: { Text("a25") }.gaugeStyle(.accessoryCircular)
        Gauge(value: progress) { Text("B") } currentValueLabel: { Text("b25") }.gaugeStyle(.accessoryCircularCapacity).tint(.orange)
        Gauge(value: progress) { Text("C") }.gaugeStyle(.accessoryLinear)
      }
      Button("More") { withAnimation { progress += 0.5 }; work.completedUnitCount += 2 }
    }
  }
}
struct Boxes: ToggleStyle {
  @Environment(\.isEnabled) private var isEnabled
  func makeBody(configuration: Configuration) -> some View {
    Button { configuration.isOn.toggle() } label: { HStack { Image(systemName: configuration.isOn ? "checkmark.square" : "square"); configuration.label; Text(isEnabled ? "own" : "own off") } }
  }
}
/// With a view of its configuration, as a style has that adds something to the default one.
struct Around: ProgressViewStyle { func makeBody(configuration: Configuration) -> some View { HStack { ProgressView(configuration); Text("around") } } }
struct Ring: ProgressViewStyle { func makeBody(configuration: Configuration) -> some View { Text("ring \(configuration.fractionCompleted ?? -1, specifier: "%.2f")") } }

struct Choices: View {
  enum Fruit: String, CaseIterable, Identifiable { case apple, pear, plum; var id: String { rawValue } }
  @State private var fruit = Fruit.apple
  @State private var size = 1
  @State private var maybe: Int?
  @State private var wheel = "b"
  @State private var name = "pear"
  @State private var more = false
  var body: some View {
    VStack(spacing: 8) {
      Picker("Fruit", selection: $fruit) { ForEach(Fruit.allCases) { Text($0.rawValue.capitalized).tag($0) } }
      Picker("Size", selection: $size) { Text("S").tag(0); Text("M").tag(1); Text("L").tag(2); if more { Text("XL").tag(3) } }.pickerStyle(.segmented)
      Picker("Maybe", selection: $maybe) { Text("Nothing").tag(Int?.none); ForEach(1..<4) { Text("Number \($0)").tag($0) } }
      Picker("By id", selection: $name) { ForEach(Fruit.allCases) { Text("id \($0.rawValue)") } }
      Picker("Wheel", selection: $wheel) { ForEach(["a", "b", "c"], id: \.self) { Text("wheel \($0)") } }.pickerStyle(.wheel).frame(height: 120)
      Text("fruit \(fruit.rawValue) size \(size) maybe \(maybe ?? -1) wheel \(wheel) name \(name)")
      Button("Add XL") { more = true; size = 3 }
    }
  }
}

struct Menus: View {
  @State private var log = "none"
  @State private var sort = "date"
  @State private var bold = false
  @State private var extra = false
  var body: some View {
    VStack(spacing: 16) {
      Menu("Actions") {
        Button("Copy") { log = "copied" }
        Button("Erase", role: .destructive) { log = "erased" }
        Button("Frozen") { log = "wrong" }.disabled(true)
        Menu("Deeper") { Button("Inner") { log = "inner" } }
        Toggle("Bold", isOn: $bold)
        Picker("Sort", selection: $sort) { Text("By date").tag("date"); Text("By name").tag("name") }
        if extra { Button("Extra") { log = "extra" } }
      }
      Menu { Button("Later") { log = "later" } } label: { Label("Primary", systemImage: "star") } primaryAction: { log = "primary" }
      Text("Hold me").padding(20).contextMenu { Button("Held") { log = "held" } }
      VStack { Text("Copy me"); Text("Not me").textSelection(.disabled) }.textSelection(.enabled)
      Button("Show extra") { extra = true }
      Text("log \(log) sort \(sort) bold \(String(bold))")
      ControlGroup { Button("One") { log = "one" }; Button("Two") { log = "two" } }
      Link("Site", destination: URL(string: "https://example.com/a")!).environment(\.openURL, OpenURLAction { log = $0.path; return .handled })
      ShareLink(item: "shared words", subject: Text("Subject")) { Text("Share it") }
      HStack { PasteButton(payloadType: String.self) { log = "pasted \($0.joined())" }; Button("Fill") { UIPasteboard.general.string = "words" } }
      Renamed(log: $log)
    }
  }
}
struct Renamed: View {
  @Binding var log: String
  var body: some View { RenameButton().renameAction { log = "renamed" } }
}

struct Styles: View {
  @State private var log = "none"
  @State private var editMode = EditMode.inactive
  var body: some View {
    VStack(spacing: 10) {
      HStack { Button("Plain") { log = "plain" }.buttonStyle(.plain); Button("Borderless") { log = "borderless" }.buttonStyle(.borderless) }
      HStack { Button("Bordered") { log = "bordered" }.buttonStyle(.bordered); Button("Prominent") { log = "prominent" }.buttonStyle(.borderedProminent) }
      HStack { Button("Small") {}.controlSize(.small); Button("Large") {}.controlSize(.large); Button("Capsule") {}.buttonBorderShape(.capsule); Button { } label: { Image(systemName: "plus") }.buttonBorderShape(.circle) }.buttonStyle(.bordered)
      HStack { Button("Delete", role: .destructive) { log = "deleted" }; Button("Cancel", role: .cancel) { log = "cancelled" } }.buttonStyle(.bordered).tint(.green)
      Button("Own") { log = "own" }.buttonStyle(Fades())
      Button("Twice") { log = "once" }.buttonStyle(Twice())
      Button("Key") { log = "key" }.keyboardShortcut("k")
      Button("Off") { log = "wrong" }.buttonStyle(.borderedProminent).disabled(true)
      HStack { Label("Both", systemImage: "star"); Label("Title only", systemImage: "star").labelStyle(.titleOnly); Label("Icon only", systemImage: "star").labelStyle(.iconOnly); Label("Mine", systemImage: "star").labelStyle(Swapped()) }
      HStack { EditButton(); Text(editMode.isEditing ? "editing" : "not editing") }.environment(\.editMode, $editMode)
      Text("log \(log)")
    }
  }
}
struct Fades: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.padding(8).opacity(configuration.isPressed ? 0.3 : 1).background(Color.yellow) } }
struct Twice: PrimitiveButtonStyle { func makeBody(configuration: Configuration) -> some View { HStack { Button(configuration).buttonStyle(.bordered); Button("trigger") { configuration.trigger() } } } }
struct Swapped: LabelStyle { func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.title; configuration.icon } } }

struct Dates: View {
  @State private var day = Date(timeIntervalSince1970: 86400 * 365.25 * 40)
  @State private var days: Set<DateComponents> = []
  @State private var color = Color.red
  private var text: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.string(from: day) }
  var body: some View {
    VStack(spacing: 8) {
      DatePicker("Day", selection: $day, displayedComponents: .date)
      DatePicker("Calendar", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).environment(\.locale, Locale(identifier: "en_US"))
      Text("day \(text)")
      ColorPicker("Paint", selection: $color, supportsOpacity: false)
      color.frame(height: 20)
      MultiDatePicker("Days", selection: $days)
      Text("chosen \(days.count)")
    }
  }
}

struct Groups: View {
  @State private var open = false
  var body: some View {
    VStack(spacing: 10) {
      LabeledContent("Version", value: "1.2")
      LabeledContent("Price", value: 3, format: .currency(code: "EUR"))
      LabeledContent { Text("custom") } label: { Text("Both"); Text("below").font(.caption) }
      LabeledContent("Mine", value: "styled").labeledContentStyle(Stacked())
      GroupBox("Box") { Text("in the box") }
      GroupBox { Text("own box") } label: { Text("Own") }.groupBoxStyle(Framed())
      DisclosureGroup("Details") { Text("hidden text"); Text("second") }
      DisclosureGroup("Bound", isExpanded: $open) { Text("bound text") }
      Button("Toggle bound") { open.toggle() }
    }
  }
}
struct Stacked: LabeledContentStyle { func makeBody(configuration: Configuration) -> some View { VStack { configuration.label; configuration.content } } }
struct Framed: GroupBoxStyle { func makeBody(configuration: Configuration) -> some View { VStack { configuration.label; configuration.content }.padding(4).background(Color.orange) } }

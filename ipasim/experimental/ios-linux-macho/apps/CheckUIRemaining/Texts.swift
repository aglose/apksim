import SwiftUI

/// An editor whose user makes letters bold, italic and underlined: from the menu, the bar over the keyboard and with keys.
struct Written: View {
  @State private var text = AttributedString("plain words")
  @State private var selection = AttributedTextSelection()
  @Environment(\.fontResolutionContext) private var context
  private var said: String {
    text.runs.map { r in
      let f = (r.swiftUI.font ?? .body).resolve(in: context)
      return "\(String(text[r.range].characters)):\(f.isBold ? "b" : "")\(f.isItalic ? "i" : "")\(r.swiftUI.underlineStyle != nil ? "u" : "")"
    }.joined(separator: "|")
  }
  var body: some View {
    VStack {
      TextEditor(text: $text, selection: $selection).frame(height: 100).accessibilityIdentifier("editor")
      Text(verbatim: said)
      Button("Choose") { selection = AttributedTextSelection(range: text.startIndex..<text.index(text.startIndex, offsetByCharacters: 5)) }
      Spacer()
    }
  }
}
/// Dates in less and less room, a line for Thai, and a shape that comes out of the one beside it.
struct Fitting: View {
  private let date = Date(timeIntervalSince1970: 1_758_600_000)               // Tuesday, 23 September 2025
  @State private var isOpen = false
  @Namespace private var space
  private var format: Date.FormatStyle { .init(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!).weekday(.wide).month(.wide).day() }
  var body: some View {
    VStack(spacing: 12) {
      ForEach([300.0, 110, 60], id: \.self) { w in Text(date, format: format).textVariant(.sizeDependent).frame(width: w).accessibilityIdentifier("date \(Int(w))") }
      Text(date, format: format).textVariant(.fixed).frame(width: 110).accessibilityIdentifier("fixed")
      Text(Measurement(value: 5, unit: UnitLength.kilometers), format: .measurement(width: .wide, usage: .asProvided).locale(Locale(identifier: "en_US"))).textVariant(.sizeDependent).frame(width: 50)
      if #available(iOS 16, *) { Text("Thai").typesettingLanguage(.init(languageCode: "th")).accessibilityIdentifier("thai") }
      Text("Usual").accessibilityIdentifier("usual")
      Gauge(value: 0.4) { Text("Fuel") } currentValueLabel: { Text("40") } markedValueLabels: { Text("half").tag(0.5) }
      GlassEffectContainer(spacing: 20) {
        HStack(spacing: 10) {
          Text("pen").frame(width: 60, height: 60).glassEffect().glassEffectID("pen", in: space)
          if isOpen { Text("note").frame(width: 60, height: 60).glassEffect().glassEffectID("note", in: space).glassEffectTransition(.matchedGeometry).accessibilityIdentifier("note") }
        }
      }
      Button(isOpen ? "Close" : "Open") { withAnimation(.linear(duration: 1)) { isOpen.toggle() } }
    }
  }
}

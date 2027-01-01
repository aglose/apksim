// Texts that the app draws itself, and lines that are further apart.
import SwiftUI

struct Mark: TextAttribute {}
/// A red box behind each run that has the mark, and each letter one point lower than the one before.
struct Marked: TextRenderer {
  var displayPadding: EdgeInsets { EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0) }
  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    print("lines \(layout.count), runs \(layout.map(\.count)), letters \(layout.flatMap { $0 }.map(\.count))")
    for line in layout {
      for run in line {
        if run[Mark.self] != nil { context.fill(Path(run.typographicBounds.rect), with: .color(.red)) }
        for (i, letter) in run.enumerated() {
          var c = context
          c.translateBy(x: 0, y: run[Mark.self] == nil ? 0 : CGFloat(i))
          c.draw(letter)
        }
      }
    }
  }
}
struct Texts: View {
  @State private var start = Date()
  @State private var origin = "none"
  @Environment(\.fontResolutionContext) private var fonts
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      (Text("ab ") + Text("cde").customAttribute(Mark()) + Text(" f")).font(.system(size: 30)).textRenderer(Marked()).accessibilityIdentifier("drawn")
      Text("one\ntwo").accessibilityIdentifier("usual")
      Text("one\ntwo").lineHeight(.exact(points: 40)).accessibilityIdentifier("exact")
      Text("one\ntwo").lineHeight(.multiple(factor: 3)).accessibilityIdentifier("triple")
      HStack { Text(.currentDate, format: .timer(countingDownIn: start ..< start.addingTimeInterval(2))); Text(.currentDate, format: .offset(to: start.addingTimeInterval(-7200), maxFieldCount: 1)) }
      Text("where").onPreferenceChange(Text.LayoutKey.self) { l in Task { @MainActor in origin = "layouts \(l.count) of \(l.first?.layout.first?.first?.count ?? 0)" } }
      Text(origin)
      Text("font " + describe(.title.bold().pointSize(31)) + describe(.system(size: 10).italic().scaled(by: 2)))
    }
  }
  private func describe(_ f: Font) -> String { let r = f.resolve(in: fonts); return "\(Int(r.pointSize)) \(r.isBold) \(r.isItalic) " }
}

/// Draws all as it is.
struct Plain: TextRenderer { func draw(layout: Text.Layout, in context: inout GraphicsContext) { for line in layout { context.draw(line) } } }
/// What is reckoned from the layout of a text, and texts and pictures with something over them.
struct Drawn: View {
  @State private var kept: [Text.LayoutKey.AnchoredLayout] = []
  @State private var turns = 0
  @State private var said = "nothing"
  @Environment(\.openURL) private var open
  private let colors = LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
  private var linked: AttributedString {
    var a = AttributedString("some words that go on for more than one line, then "), b = AttributedString("a link"), c = AttributedString(" at the end")
    a.font = .system(size: 14); b.link = URL(string: "https://example.com/end"); b.font = .system(size: 30); c.font = .system(size: 14)
    return a + b + c
  }
  var body: some View {
    let _ = turns
    VStack(spacing: 14) {
      Text("said \(said)")
      // Every update of the overlay reads the layouts, and what it shows is laid out after the text.
      Text("boxed").font(.system(size: 30)).accessibilityIdentifier("boxed")
        .overlayPreferenceValue(Text.LayoutKey.self) { l in GeometryReader { g in ForEach(l.indices, id: \.self) { i in box(l[i].layout, g[l[i].origin]) } } }
      // Made anew with each update, from new objects: it is the same text all the same.
      (Text(Image(systemName: "star")) + Text(" kept").foregroundStyle(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .black })) + Text("!").customAttribute(Mark()))
        .foregroundStyle(.orange).environment(\.openURL, OpenURLAction { _ in turns += 1; return .handled })
        .onPreferenceChange(Text.LayoutKey.self) { l in kept = l }
      Text("layouts \(kept.count)")
      HStack {
        Text("painted").font(.system(size: 30, weight: .black)).textRenderer(Plain()).foregroundStyle(colors).accessibilityIdentifier("painted").onTapGesture { said = "painted" }
        Text("untouched").textRenderer(Plain()).onTapGesture { said = "drawn" }
        Image(systemName: "square.fill").resizable().frame(width: 40, height: 40).foregroundStyle(colors).accessibilityIdentifier("picture").onTapGesture { said = "picture" }
      }
      Text(linked).lineSpacing(12).frame(width: 200).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("linked").environment(\.openURL, OpenURLAction { said = $0.lastPathComponent; return .handled })
      Text(linked).lineLimit(4).multilineTextAlignment(.trailing).frame(width: 200).accessibilityIdentifier("limited").environment(\.openURL, OpenURLAction { said = "limited " + $0.lastPathComponent; return .handled })
    }
  }
  private func box(_ l: Text.Layout, _ at: CGPoint) -> some View {
    ForEach(l.indices, id: \.self) { i in
      let r = l[i].typographicBounds.rect
      Rectangle().stroke(.red, lineWidth: 2).frame(width: r.width, height: r.height).offset(x: at.x + r.minX, y: at.y + r.minY)
    }
  }
}

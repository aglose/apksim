import SwiftUI

// What a Text makes of its key, and what the environment does to a text, a symbol and a button: by the modifiers, and by the keys, which is
// what Xcode writes into an app for them. check.py looks at the screen.

@main struct CheckUITextApp: App { var body: some Scene { WindowGroup { Root() } } }

struct Root: View {
  @State private var page = "Keys"
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 10) { ForEach(["Keys", "Lines", "Colors", "Unread"], id: \.self) { p in Button(p) { page = p } } }
      switch page {
      case "Keys": Keys()
      case "Lines": Lines()
      case "Colors": Colors()
      default: Unread()
      }
    }
    .padding(8)
  }
}

struct Keys: View {
  let german = Locale(identifier: "de_DE"), noon = Date(timeIntervalSince1970: 1_700_000_000), user = "a*b*c"
  @Environment(\.locale) private var locale
  var body: some View {
    VStack(spacing: 4) {
      Text("greeting.key")
      Text(verbatim: "greeting.key")
      Text("\(1_234_567) views")
      Text("Year \(2024)")
      Text("\(1234.5, specifier: "%.1f") l \(255, specifier: "%x")")
      Group {
        Text("greeting.key")
        Text("\(1234.5, specifier: "%.1f") kg")
        Text("\(noon, style: .date)")
      }.environment(\.locale, german)
      Text("**Bold** and *\(user)* [here](https://example.com) at 100%")
      Text("2 * 3 = \(2 * 3), \(Text("red").foregroundColor(.red)) *and \(Text("blue").foregroundColor(.blue))*")
      Text("\(1) files in \(user)")
      Text("\(1200) files in \(Text(user).bold())")
      Text("on \(noon, style: .date)")
      Text("of \(noon, format: .dateTime.year()) and \(NSNumber(value: 5), formatter: NumberFormatter())")
      Text(noon, style: .date)
      if #available(iOS 16, *) { Text(LocalizedStringResource("res \(3000)")) }
    }
    .font(.footnote)
  }
}

let long = "one two three four five six seven eight nine ten eleven twelve"
struct Lines: View {
  var body: some View {
    VStack(spacing: 6) {
      Group {
        Text("free " + long)
        Text("one " + long).lineLimit(1)
        Text("two " + long).environment(\.lineLimit, 2)
        Text("wide " + long).lineSpacing(20)
        Text("small enough for a line").minimumScaleFactor(0.3).lineLimit(1)
        Text("trailing words\ny").multilineTextAlignment(.trailing)
        Text("centered words\ny").environment(\.multilineTextAlignment, .center)
        Text("lost \(long)").truncationMode(.head).lineLimit(1)
        Text("Upper \(1)").textCase(.uppercase)
        Text("Lower \(1)").environment(\.textCase, .lowercase)
      }
      .frame(width: 130)
      HStack(spacing: 0) { Text("<"); Image(systemName: "star"); Text("|"); Image(systemName: "star").imageScale(.large); Text(">") }
    }
  }
}

struct Traits: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.horizontalSizeClass) private var h
  @Environment(\.verticalSizeClass) private var v
  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.displayScale) private var scale
  func name(_ c: UserInterfaceSizeClass?) -> String { c == .compact ? "compact" : c == .regular ? "regular" : "nothing" }
  var body: some View { Text(verbatim: "\(scheme) \(name(h)) \(name(v)) \(size) \(scale > 1)") }
}
struct Colors: View {
  @State private var n = 0
  var body: some View {
    VStack(spacing: 10) {
      Traits()
      HStack { Traits() }.environment(\.colorScheme, .dark).environment(\.horizontalSizeClass, .regular)
      Button("tinted") { n += 1 }.tint(.red)
      Button("tinted by its key") { n += 1 }.environment(\.tintColor, .red)
      Button("tinted by a style") { n += 1 }.tint(AnyShapeStyle(.red))
      Button("accented") { n += 1 }.accentColor(.red)
      Button("plain blue") { n += 1 }
      Text("label").foregroundStyle(.primary)
      Text("label in dark").colorScheme(.dark)
      Text("count \(n)")
    }
  }
}

/// The first is not here yet, and an app must not have to find out by itself. The others were not.
struct Unread: View {
  var body: some View {
    VStack { Button("large") {}.environment(\.controlSize, .large); Text("last") }
      .environment(\.symbolColorRenderingMode, .gradient)
      .symbolRenderingMode(.multicolor).buttonBorderShape(.capsule).listRowSpacing(4).contentTransition(.opacity).menuIndicator(.hidden).textContentType(.name)
  }
}

/// Documented forms that only have to compile: a ShareLink is not on the screen yet.
@ViewBuilder func forms() -> some View {
  ShareLink(item: "x")
  ShareLink("Send", item: URL(string: "https://example.com")!)
  ShareLink("Send all", items: ["a", "b"], preview: { SharePreview($0) })
  ShareLink("Links", items: [URL(string: "https://example.com")!])
  Text("a").scenePadding().scenePadding(.minimum, edges: .top)
}

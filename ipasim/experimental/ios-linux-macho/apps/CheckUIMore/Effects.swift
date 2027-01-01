// Effects of the app's own, symbols that move, layers made from preferences, and the values of the environment.
import SwiftUI
import WidgetKit

struct Shake: GeometryEffect {
  var turns: CGFloat
  var animatableData: CGFloat { get { turns } set { turns = newValue } }
  func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: size.width / 2 * turns, y: 0)) }
}
struct Same: View, Equatable { let n: Int; var body: some View { Text("same \(n)") } }
struct Width: PreferenceKey { static var defaultValue: CGFloat { 0 }; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) } }

struct Effects: View {
  @State private var turns: CGFloat = 0
  @State private var bounces = 0
  @State private var isGone = false
  var body: some View {
    VStack(spacing: 20) {
      Color.red.frame(width: 100, height: 40).modifier(Shake(turns: turns))
      Color.blue.frame(width: 100, height: 40).modifier(Shake(turns: 1).ignoredByLayout())
      Button("shake") { turns = 1 }
      Same(n: 1).equatable().animation(.default, value: turns)
      Image(systemName: "star.fill").symbolEffect(.bounce, value: bounces).accessibilityIdentifier("bouncing")
      Image(systemName: "heart.fill").symbolEffect(.disappear, isActive: isGone).symbolEffect(.pulse, options: .repeat(2), isActive: bounces > 0).accessibilityIdentifier("heart")
      Image(systemName: "circle.fill").symbolEffect(.scale.up, isActive: isGone).foregroundStyle(.green)
      Button("bounce") { bounces += 1; isGone.toggle() }
      Text("wide").frame(width: 120, height: 30).preference(key: Width.self, value: 120)
        .overlayPreferenceValue(Width.self, alignment: .bottomTrailing) { w in Color.orange.frame(width: w / 4, height: 10) }
        .backgroundPreferenceValue(Width.self) { w in Color.gray.opacity(w > 0 ? 0.3 : 0) }
    }
  }
}

@available(iOS 16, *)
struct Rendering: View {
  @Environment(\.widgetRenderingMode) private var mode
  struct Inside: View {
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View { Text(mode == .accented ? "widget accented" : "wrong") }
  }
  var body: some View { VStack { Text(mode == .fullColor ? "widget in color" : "wrong"); Inside().environment(\.widgetRenderingMode, .accented) } }
}

struct Keys: View {
  @Environment(\.calendar) private var calendar
  @Environment(\.timeZone) private var zone
  @Environment(\.undoManager) private var undo
  @Environment(\.pixelLength) private var pixel
  @Environment(\.legibilityWeight) private var weight
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.isLuminanceReduced) private var dim
  @Environment(\.accessibilityReduceTransparency) private var plain
  @Environment(\.accessibilityVoiceOverEnabled) private var voice
  @Environment(\.accessibilityDifferentiateWithoutColor) private var shapes
  @Environment(\.backgroundProminence) private var prominence
  @Environment(\.displayScale) private var scale
  static let moment = Date(timeIntervalSince1970: 0)
  struct Zone: View { @Environment(\.timeZone) var zone; var body: some View { Text("zone \(zone.secondsFromGMT())") } }
  var body: some View {
    VStack {
      Text("pixel \(pixel * scale == 1 ? "right" : "wrong"), undo \(undo == nil ? "none" : "there")")
      Text("weight \(weight == nil ? "none" : "some"), contrast \(contrast == .standard ? "standard" : "more"), dim \(String(dim))")
      Text("plain \(String(plain)), voice \(String(voice)), shapes \(String(shapes)), prominence \(prominence == .standard ? "standard" : "more")")
      Text("calendar \(String(calendar == .current)), zone \(String(zone == .current))")
      if #available(iOS 16, *) { Rendering() }
      HStack { Text("^[\(2) item](inflect: true)"); Text("^[\(1) box](inflect: true) left"); Text("^[\(3) box](inflect: true) left") }
      Zone().environment(\.timeZone, TimeZone(secondsFromGMT: 7200)!)
      Text(Self.moment, style: .time).environment(\.timeZone, TimeZone(secondsFromGMT: 7200)!).environment(\.locale, Locale(identifier: "de_DE"))
      Text(Date(timeIntervalSinceNow: 400 * 86400 + 60), style: .relative)
      Text(Date(timeIntervalSinceNow: -100 * 86400), style: .offset)
    }
  }
}

struct Phases: View {
  @Environment(\.scenePhase) private var phase
  var body: some View { Text("phases").onChange(of: phase) { p in print("phase \(p)") } }
}

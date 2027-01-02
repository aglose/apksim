import SwiftUI

// Each thing that is drawn, 80 by 40 points beside its name: check.py looks at the colors at places of it.

@main struct CheckUIDrawApp: App { var body: some Scene { WindowGroup { Root() } } }

struct Root: View {
  @State private var page = "Shapes"
  @State private var said = "nothing"
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) { ForEach(["Shapes", "Paint", "Effects", "Canvas", "Images", "Text", "More", "Calm"], id: \.self) { p in Button(p) { page = p } } }.font(.footnote)
      switch page {
      case "Shapes": Shapes()
      case "Paint": Paint()
      case "Effects": Effects()
      case "Canvas": Canvases()
      case "Images": Images()
      case "Text": Texts(said: $said)
      case "Calm": Calm()
      default: More(said: $said)
      }
      Text("said \(said)")
      Spacer(minLength: 0)
    }
    .padding(8)
  }
}
struct Row<C: View>: View {
  let name: String, content: C
  init(_ n: String, @ViewBuilder _ c: () -> C) { name = n; content = c() }
  var body: some View { HStack(spacing: 0) { Text(name).font(.caption).frame(width: 110, alignment: .leading); content.frame(width: 80, height: 40) } }
}

struct Wedge: Shape {
  var depth: CGFloat
  var animatableData: CGFloat { get { depth } set { depth = newValue } }
  func path(in r: CGRect) -> Path {
    Path { p in
      p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
      p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * depth)); p.closeSubpath()
    }
  }
}
struct Shapes: View {
  @State private var depth: CGFloat = 0.5
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Row("rectangle") { Rectangle().fill(Color.red) }
      Row("circle") { Circle().fill(.red) }
      Row("ellipse") { Ellipse().foregroundColor(.red) }
      Row("capsule") { Capsule().foregroundStyle(.red) }
      Row("rounded") { RoundedRectangle(cornerRadius: 16).fill(.red) }
      Row("stroke") { Rectangle().stroke(.red, lineWidth: 8) }
      Row("border") { Rectangle().strokeBorder(.red, lineWidth: 8) }
      Row("dashed") { Path { $0.move(to: CGPoint(x: 0, y: 20)); $0.addLine(to: CGPoint(x: 80, y: 20)) }.stroke(.red, style: StrokeStyle(lineWidth: 10, dash: [20, 20])) }
      Row("trim") { Path { $0.move(to: CGPoint(x: 0, y: 20)); $0.addLine(to: CGPoint(x: 80, y: 20)) }.trim(from: 0.25, to: 0.5).stroke(.red, lineWidth: 10) }
      Row("inset") { Rectangle().inset(by: 10).fill(.red) }
      Row("wedge") { Button { depth = 1 } label: { Wedge(depth: depth).fill(.red).contentShape(Rectangle()) } }
      Row("even-odd") { Path { $0.addRect(CGRect(x: 0, y: 0, width: 80, height: 40)); $0.addRect(CGRect(x: 20, y: 10, width: 40, height: 20)) }.fill(.red, style: FillStyle(eoFill: true)) }
      Row("moved") { Rectangle().size(width: 20, height: 20).offset(x: 60, y: 0).fill(.red) }
      Row("turned") { Rectangle().size(width: 40, height: 40).rotation(.degrees(90), anchor: .center).fill(.red) }
    }
  }
}
private enum BeatKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues { var beat: Int { get { self[BeatKey.self] } set { self[BeatKey.self] = newValue } } }
/// Much that is painted, and a value of the environment above it that none of it looks at: with another one nothing here is drawn again.
struct Calm: View {
  private struct Heard: View { @Environment(\.beat) var beat; var body: some View { Text("beat \(beat)") } }
  @State private var beat = 0
  @State private var other = false
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Heard()
      Button("Beat") { beat += 1 }
      Button("Other colors") { other.toggle() }
      VStack(alignment: .leading, spacing: 4) {
        Row("radial") { RadialGradient(colors: [other ? .green : .red, .blue.opacity(0.5)], center: .center, startRadius: 0, endRadius: 40) }
        Row("linear") { LinearGradient(colors: [.primary, .secondary.opacity(0.5)], startPoint: .leading, endPoint: .trailing) }
        Row("shadowed") { Circle().fill(.red.gradient.shadow(.drop(radius: 3))) }
        Row("line") { Capsule().stroke(.linearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: 4, dash: [6, 4])) }
        Row("image") { Rectangle().fill(ImagePaint(image: Image(uiImage: Calm.dot))) }
        Row("words") { VStack { Text("faint").foregroundStyle(.primary.opacity(0.5)); Text("wide").tracking(3).foregroundStyle(.blue) } }
        Row("painted") { Text("painted").foregroundStyle(.linearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)) }
        Row("symbol") { Image(systemName: "star.fill").foregroundStyle(.red) }
      }
    }
    .environment(\.beat, beat)
  }
  static let dot = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 5, height: 5)) }
}
struct Paint: View {
  let two = [Color.red, .blue]
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Row("linear") { LinearGradient(colors: two, startPoint: .leading, endPoint: .trailing) }
      Row("linear shape") { Capsule().fill(LinearGradient(gradient: Gradient(colors: two), startPoint: .top, endPoint: .bottom)) }
      Row("radial") { RadialGradient(colors: two, center: .center, startRadius: 0, endRadius: 40) }
      Row("angular") { AngularGradient(colors: [.red, .blue, .red], center: .center) }
      Row("elliptical") { EllipticalGradient(colors: two) }
      Row("stops") { Rectangle().fill(.linearGradient(stops: [.init(color: .red, location: 0.5), .init(color: .blue, location: 0.5)], startPoint: .leading, endPoint: .trailing)) }
      Row("material") { ZStack { HStack(spacing: 0) { Color.black; Color.white }; Rectangle().fill(.regularMaterial).padding(.vertical, 10) } }
      Row("background") { Text("b").frame(width: 40, height: 20).background(Color.red).frame(width: 80, height: 40).background(.blue, in: Capsule()) }
      Row("overlay") { Color.blue.overlay(alignment: .topLeading) { Color.red.frame(width: 20, height: 20) } }
      Row("frame line") { Color.blue.border(Color.red, width: 6) }
      Row("levels") { HStack(spacing: 0) { Rectangle(); Rectangle().fill(.secondary); Rectangle().fill(.tertiary) }.foregroundStyle(.red, .blue, .green) }
      Row("two over") { if #available(iOS 17, *) { Rectangle().fill(.blue).stroke(.red, lineWidth: 8) } }
      Row("mesh") { MeshGradient(width: 3, height: 2, points: [[0, 0], [0.5, 0], [1, 0], [0, 1], [0.5, 1], [1, 1]], colors: [.red, .red, .blue, .red, .red, .blue]) }
      Row("wide mask") { LinearGradient(colors: two, startPoint: .leading, endPoint: .trailing).mask { Circle() } }
    }
  }
}
struct Effects: View {
  let half = HStack(spacing: 0) { Color.red; Color.blue }
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Row("opacity") { Color.red.opacity(0.5) }
      Row("view opacity") { half.opacity(0.5) }
      Row("hidden") { half.hidden() }
      Row("scale") { half.scaleEffect(0.5) }
      Row("scale corner") { half.scaleEffect(x: 0.5, y: 0.5, anchor: .topLeading) }
      Row("rotate") { half.rotationEffect(.degrees(180)) }
      Row("clip") { half.clipShape(Circle()) }
      Row("clip path") { half.clipShape(Wedge(depth: 1)) }
      Row("corners") { half.cornerRadius(20) }
      Row("shadow") { Color.white.frame(width: 40, height: 20).shadow(color: .red, radius: 0, x: 20, y: 0) }
      Row("blur") { HStack(spacing: 0) { Color.red; Color.white }.blur(radius: 8) }
      Row("gray") { half.grayscale(1) }
      Row("inverted") { half.colorInvert() }
      Row("multiply") { ZStack { Color.yellow; Color(red: 0, green: 1, blue: 1).blendMode(.multiply) } }
      Row("turned over") { half.rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)) }
    }
  }
}
struct Canvases: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Row("fill") { Canvas { c, z in c.fill(Path(CGRect(x: 0, y: 0, width: z.width / 2, height: z.height)), with: .color(.red)) } }
      Row("copies") { Canvas { c, z in
        var d = c
        d.translateBy(x: 40, y: 0); d.opacity = 0.5
        d.fill(Path(CGRect(x: 0, y: 0, width: 20, height: 40)), with: .color(.red))
        c.fill(Path(CGRect(x: 0, y: 0, width: 20, height: 40)), with: .color(.blue))
      } }
      Row("gradient") { Canvas { c, z in c.fill(Path(CGRect(origin: .zero, size: z)), with: .linearGradient(Gradient(colors: [.red, .blue]), startPoint: .zero, endPoint: CGPoint(x: z.width, y: 0))) } }
      Row("clip to") { Canvas { c, z in c.clip(to: Path(ellipseIn: CGRect(x: 20, y: 0, width: 40, height: 40))); c.fill(Path(CGRect(origin: .zero, size: z)), with: .color(.red)) } }
      Row("symbols") { Canvas { c, z in if let s = c.resolveSymbol(id: "a") { c.draw(s, at: CGPoint(x: 20, y: 20)); c.draw(s, at: CGPoint(x: 60, y: 20)) } } symbols: { Circle().fill(.red).frame(width: 20, height: 20).tag("a") } }
      Row("words") { Canvas { c, z in c.draw(Text("MMMM").font(.system(size: 30, weight: .black)).foregroundColor(.red), at: CGPoint(x: 40, y: 20)) } }
      Row("filter") { Canvas { c, z in c.addFilter(.blur(radius: 6)); c.fill(Path(CGRect(x: 0, y: 0, width: 40, height: 40)), with: .color(.red)) } }
      Row("threshold") { Canvas { c, z in
        c.addFilter(.alphaThreshold(min: 0.25, max: 0.75, color: .green))
        c.drawLayer { layer in
          for i in 1...3 {
            layer.fill(Path(CGRect(x: i * 20, y: 0, width: 20, height: 40)), with: .color(.blue.opacity([0.1, 0.5, 1.0][i - 1])))
          }
        }
      } }
      Row("alpha tint") { Canvas { c, z in
        c.addFilter(.alphaMultiply(.red.opacity(0.5)))
        c.fill(Path(CGRect(x: 0, y: 0, width: 40, height: 20)), with: .color(.blue))
        c.fill(Path(CGRect(x: 40, y: 0, width: 40, height: 20)), with: .color(.green.opacity(0.5)))
      } }
      Row("layer") { Canvas { c, z in c.drawLayer { l in l.opacity = 0.5; l.fill(Path(CGRect(x: 0, y: 0, width: 40, height: 40)), with: .color(.red)) } } }
      Row("upside") { Canvas { c, z in c.draw(Image(uiImage: corner), in: CGRect(origin: .zero, size: z)) } }
      Row("drawn image") { if #available(iOS 16, *) { Image(size: CGSize(width: 80, height: 40), opaque: false) { c in c.fill(Path(CGRect(x: 40, y: 0, width: 40, height: 40)), with: .color(.red)) } } }
      Row("rendered") { if #available(iOS 16, *) { Image(uiImage: ImageRenderer(content: HStack(spacing: 0) { Color.red; Color.blue }.frame(width: 80, height: 40)).uiImage ?? UIImage()) } }
    }
  }
}
/// Red at the upper left.
let corner = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { c in
  UIColor.systemBlue.setFill(); c.fill(CGRect(x: 0, y: 0, width: 20, height: 20)); UIColor.systemRed.setFill(); c.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
}
struct Images: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Row("own size") { Image(uiImage: corner) }
      Row("stretched") { Image(uiImage: corner).resizable() }
      Row("tiled") { Image(uiImage: corner).resizable(resizingMode: .tile) }
      Row("template") { Image(uiImage: corner).renderingMode(.template).resizable().foregroundColor(.green) }
      Row("symbol") { Image(systemName: "square.fill").font(.system(size: 34)).foregroundColor(.red) }
      Row("overhang") {
        HStack(spacing: 0) { Image(systemName: "rotate.left"); Image(systemName: "rotate.right") }.font(.system(size: 30))
      }
      Row("large symbol") { Image(systemName: "square.fill").resizable().foregroundColor(.red) }
      Row("variant") { Image(systemName: "square").symbolVariant(.fill).font(.system(size: 34)).foregroundColor(.red) }
      Row("painted") { Image(systemName: "square.fill").resizable().foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)) }
      Row("paint of it") { Rectangle().fill(ImagePaint(image: Image(uiImage: corner))) }
      Row("from a file") { AsyncImage(url: file) { $0.resizable() } placeholder: { Color.yellow } }
      Row("from nowhere") { AsyncImage(url: URL(fileURLWithPath: "/nowhere.png")) { p in if p.error != nil { Color.red } else { Color.yellow } } }
    }
  }
  let file: URL = {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("corner.png")
    try? corner.pngData()?.write(to: u); return u
  }()
}
struct Texts: View {
  @Binding var said: String
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("bold after font").font(.title2).bold()
      Text("light in bold").font(.title2).fontWeight(.regular).padding(0).font(.body)
      VStack(alignment: .leading) { Text("bold by its view").font(.title2) }.modifier(Bold())
      Text("MMMMMM").font(.system(size: 34, weight: .black)).foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))
      Text("Go to [the page](https://example.com/a) now").environment(\.openURL, OpenURLAction { said = $0.absoluteString; return .handled })
      Text("underlined").underline(true, color: .red) + Text(" struck").strikethrough(color: .red)
      Text("star \(Image(systemName: "star.fill")) here").foregroundColor(.red)
      Text("a covered text").redacted(reason: .placeholder)
      Text("secret").privacySensitive().redacted(reason: .privacy)
      Text("not secret").redacted(reason: .privacy)
      if #available(iOS 16, *) { Text("reserved").lineLimit(3, reservesSpace: true).background(Color.yellow) }
      Text(Date().addingTimeInterval(-61), style: .timer)
      Text(Date().addingTimeInterval(8000), style: .relative)
      Text("large").dynamicTypeSize(.accessibility5)
      Text("s p a c e d").kerning(10).font(.body)
    }
  }
}
struct Bold: ViewModifier { func body(content: Content) -> some View { if #available(iOS 16, *) { content.bold() } else { content } } }
struct More: View {
  @Binding var said: String
  @State private var isDark = false
  @ScaledMetric private var ten: CGFloat = 10
  @Environment(\.colorScheme) private var scheme
  @Environment(\.self) private var all
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: "scheme \(scheme) ten \(ten)")
      Button("Dark") { isDark.toggle() }
      if #available(iOS 17, *) { Text(verbatim: "resolved \(Color(red: 1, green: 0.5, blue: 0).resolve(in: all))") }
      Row("hit") { Button { said = "hit" } label: { Color.red.clipShape(Circle()) } }
      Row("hit all") { Button { said = "hit all" } label: { Circle().fill(.red).frame(width: 80, height: 40).contentShape(Rectangle()) } }
      Row("glass") { Text("g").frame(width: 80, height: 40).glassEffect() }
      Changing()
      Label("a label", systemImage: "star")
      Color.red.frame(height: 20).background(.blue)
    }
    .preferredColorScheme(isDark ? .dark : nil)
  }
}
struct Changing: View {
  @State private var n = 1
  var body: some View {
    HStack {
      Button("Count") { withAnimation { n += 1 } }
      if #available(iOS 16, *) { Text(verbatim: "count \(n)").contentTransition(.numericText()) }
      Text("copied text").textSelection(.enabled)
      Text(verbatim: "5 km").accessibilityLabel(Text(verbatim: "five kilometers"))
    }
  }
}

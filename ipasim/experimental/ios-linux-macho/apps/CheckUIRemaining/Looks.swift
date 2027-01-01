import SwiftUI

private struct Cell<V: View>: View {
  let name: String, content: V
  init(_ n: String, @ViewBuilder _ c: () -> V) { name = n; content = c() }
  var body: some View { content.frame(width: 100, height: 100).accessibilityElement().accessibilityIdentifier(name) }
}
/// Modes, blurs and styles of views.
struct Blends: View {
  var body: some View {
    VStack(spacing: 20) {
      // 0.8 and 0.5 grey make 0.3.
      Cell("darker") { ZStack { Color(white: 0.8); Color(white: 0.5).blendMode(.plusDarker) } }
      Cell("clear") { ZStack { Color.white; Color.red.frame(width: 60, height: 60).padding(20).background(Color.red).blur(radius: 10, opaque: false) } }
      Cell("opaque") { ZStack { Color.white; Color.red.blur(radius: 10, opaque: true) } }
      // The gradient ends far below, so that all of the shape has nearly the first colour.
      Cell("within") { Rectangle().fill(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom).in(CGRect(x: 0, y: 0, width: 100, height: 1000))) }
    }
    .onAppear {
      let c = UnitCurve.circularEaseInOut, i = c.inverse
      print("inverse", [0.0, 0.1, 0.4, 0.5, 0.7, 1].allSatisfy { abs(i.value(at: c.value(at: $0)) - $0) < 1e-6 }, i.inverse == c)
    }
  }
}
/// The same in a Canvas.
struct Layers: View {
  var body: some View {
    VStack(spacing: 20) {
      Cell("inner") {
        Canvas { g, z in
          g.addFilter(.shadow(color: .black, radius: 8, blendMode: .sourceAtop, options: [.shadowAbove, .invertsAlpha]))
          g.fill(Path(CGRect(x: 10, y: 10, width: 80, height: 80)), with: .color(.yellow))
        }
      }
      Cell("backdrop") {
        Canvas { g, z in
          g.fill(Path(CGRect(x: 0, y: 0, width: 50, height: 100)), with: .color(.red))
          g.fill(Path(CGRect(x: 50, y: 0, width: 50, height: 100)), with: .color(.blue))
          g.drawLayer { l in l.addFilter(.colorInvert()); l.fill(Path(CGRect(x: 0, y: 50, width: 100, height: 50)), with: .backdrop) }
        }
      }
      Cell("tiled") {
        Canvas { g, z in
          let one = Image(size: CGSize(width: 20, height: 20)) { i in i.fill(Path(CGRect(x: 0, y: 0, width: 10, height: 20)), with: .color(.black)); i.fill(Path(CGRect(x: 10, y: 0, width: 10, height: 20)), with: .color(.green)) }
          g.fill(Path(CGRect(origin: .zero, size: z)), with: .tiledImage(one, origin: CGPoint(x: 5, y: 0)))
        }
      }
      Cell("apart") {
        Canvas { g, z in
          g.fill(Path(CGRect(origin: .zero, size: z)), with: .color(white: 0.5))
          g.addFilter(.shadow(color: .red, radius: 0, x: 40, blendMode: .multiply, options: .disablesGroup))
          g.fill(Path(CGRect(x: 10, y: 30, width: 40, height: 40)), with: .color(.white))
        }
      }
    }
  }
}
struct Plates: View {
  @State private var n = 0
  var body: some View {
    ZStack {
      LinearGradient(colors: [.orange, .purple], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
      VStack(spacing: 20) {
        Button("Glass \(n)") { n += 1 }.buttonStyle(.glass)
        Button("Prominent") { n += 10 }.buttonStyle(.glassProminent)
        Button("Clear") { n += 100 }.buttonStyle(.glass(.clear)).buttonBorderShape(.roundedRectangle(radius: 4))
        Seen().padding().background(.thinMaterial)
        Seen()
      }
    }
  }
  struct Seen: View { @Environment(\.backgroundMaterial) var m; var body: some View { Text(m == nil ? "no material" : "a material") } }
}

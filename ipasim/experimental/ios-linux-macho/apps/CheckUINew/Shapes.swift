// Corners that follow those around them, and plates of glass that belong together.
import SwiftUI

struct Shapes: View {
  var body: some View {
    VStack(spacing: 20) {
      ZStack {
        RoundedRectangle(cornerRadius: 40).fill(.red)
        ConcentricRectangle().fill(.blue).padding(10)
      }
      .frame(width: 200, height: 200).containerShape(RoundedRectangle(cornerRadius: 40))
      ConcentricRectangle(corners: .fixed(20)).fill(.blue).frame(width: 100, height: 100)
      Color.green.frame(width: 100, height: 40).backgroundExtensionEffect()
      Text("shapes")
    }
  }
}
struct Plates: View {
  @Namespace private var space
  @State private var isOpen = false
  var body: some View {
    GlassEffectContainer(spacing: 20) {
      VStack(spacing: 20) {
        HStack(spacing: 4) {
          ForEach(0 ..< 3) { i in Text("p\(i)").frame(width: 50, height: 50).glassEffect().glassEffectUnion(id: i < 2 ? 0 : 1, namespace: space) }
        }
        Text("first").padding().glassEffect().glassEffectID("a", in: space)
        if isOpen { Text("second").padding().glassEffect().glassEffectID("b", in: space).glassEffectTransition(.materialize) }
        Button("open") { withAnimation { isOpen.toggle() } }
      }
    }
  }
}

/// A view that goes on under the bars: there once, whatever is seen of it.
struct Echoes: View {
  @State private var appeared = 0
  @State private var started = 0
  @State private var isOn = true
  @State private var isGreen = false
  var body: some View {
    VStack(spacing: 20) {
      Stripes(isGreen: isGreen, appeared: $appeared, started: $started).backgroundExtensionEffect(isEnabled: isOn).accessibilityIdentifier("stripes")
      Text("appeared \(appeared) started \(started)")
      Button("Green") { isGreen = true }
      Button("Off") { isOn = false }
      Spacer()
    }
  }
}
struct Stripes: View {
  let isGreen: Bool
  @Binding var appeared: Int
  @Binding var started: Int
  var body: some View {
    VStack(spacing: 0) { (isGreen ? Color.green : .red).frame(height: 80); Color.blue.frame(height: 60) }
      .onAppear { appeared += 1 }.task { started += 1 }
  }
}

import SwiftUI

// One view with each kind of shader effect, side by side. Where shaders are not run, the views are as they were without.
@main
struct CheckEffectsApp: App {
    var body: some Scene { WindowGroup { Effects() } }
}
struct Effects: View {
    @State private var amount = 20.0
    private func plate(_ name: String) -> some View {
        VStack(spacing: 0) { Color.red; Color.blue }.frame(width: 120, height: 80).overlay(Text(name).foregroundStyle(.white)).accessibilityIdentifier(name)
    }
    var body: some View {
        VStack(spacing: 12) {
            plate("swapped").colorEffect(ShaderLibrary.swapped())
            plate("striped").colorEffect(ShaderLibrary.striped(.float(8), .color(.green)))
            plate("shifted").distortionEffect(ShaderLibrary.shifted(.boundingRect, .float(amount)), maxSampleOffset: CGSize(width: 40, height: 0))
            plate("mosaic").layerEffect(ShaderLibrary.mosaic(.float(10)), maxSampleOffset: CGSize(width: 10, height: 10))
            Rectangle().fill(ShaderLibrary.ramp(.boundingRect, .floatArray([0, 1, 0]))).frame(width: 120, height: 80).accessibilityIdentifier("ramp")
            Button("More") { withAnimation { amount += 20 } }
        }
    }
}

import SwiftUI

// A tile for each kind of argument of a shader, and shaders in a visual effect, in text, and switched off.
@main
struct CheckShaderArgumentsApp: App {
    var body: some Scene { WindowGroup { Tiles() } }
}
struct Tiles: View {
    @State private var state = "compiling"
    private var picture: UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).image { c in
            for (n, k) in [UIColor.red, .green, .blue, .white].enumerated() { k.setFill(); c.fill(CGRect(x: n % 2, y: n / 2, width: 1, height: 1)) }
        }
    }
    private func tile(_ name: String, _ shader: Shader) -> some View {
        HStack { Rectangle().fill(shader).frame(width: 60, height: 40).accessibilityElement().accessibilityLabel(name); Text(name).frame(width: 120, alignment: .leading) }
    }
    var body: some View {
        let library = ShaderLibrary.default
        VStack(spacing: 6) {
            tile("float2", library.fromFloat2(.float2(CGFloat(0.25), CGFloat(0.75))))
            tile("point", library.fromFloat2(.float2(CGPoint(x: 1, y: 0.5))))
            tile("float3", library.fromFloat3(.float3(0.25, 0.5, 0.75)))
            tile("float4", library.fromFloat4(.float4(0.25, 0.5, 0.25, 1.0)))
            tile("colors", library.fromColors(.boundingRect, .colorArray([Color(red: 1, green: 0, blue: 0), Color(red: 0, green: 1, blue: 0), Color(red: 0, green: 0, blue: 1)])))
            tile("data", library.fromData(.data(Data([255, 128, 0]))))
            tile("image", ShaderFunction(library: library, name: "fromImage")(.boundingRect, .image(Image(uiImage: picture))))
            HStack {
                Rectangle().frame(width: 60, height: 40).visualEffect { content, place in content.colorEffect(ShaderLibrary.fromPlace(.float2(place.size))) }.accessibilityElement().accessibilityLabel("place")
                Text("place").frame(width: 120, alignment: .leading)
            }
            HStack {
                HStack(spacing: 0) { Color.black.frame(width: 30); Color.white.frame(width: 30) }.frame(height: 40).layerEffect(library.blurred(.float(5)), maxSampleOffset: CGSize(width: 5, height: 0))
                    .accessibilityElement().accessibilityLabel("layer")
                Text("layer").frame(width: 120, alignment: .leading)
            }
            HStack {
                Color(red: 0, green: 0, blue: 1).frame(width: 60, height: 40).colorEffect(library.fromPlace(.float2(60, 40)), isEnabled: false).accessibilityElement().accessibilityLabel("off")
                Text("off").frame(width: 120, alignment: .leading)
            }
            Text("in text").font(.largeTitle.bold()).foregroundStyle(library.fromFloat3(.float3(1.0, 0.0, 1.0)))
            Text(state)
        }
        .task {
            guard #available(iOS 18, *) else { state = "drawn without compile(as:), which came with iOS 18"; return }
            do { try await library.fromFloat3(.float3(0.0, 0.0, 0.0)).compile(as: .shapeStyle); state = "compiled" } catch { state = "\(error)" }
        }
    }
}

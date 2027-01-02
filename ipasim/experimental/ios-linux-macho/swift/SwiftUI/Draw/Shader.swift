// Shaders of an app, written in Metal. Metal's part (frameworks/System/Metal/Effects.m) runs them; it is loaded when the first one is asked for.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

@dynamicMemberLookup public struct ShaderLibrary: Equatable, @unchecked Sendable {
  enum Source: Equatable { case bundle(Bundle), data(Data), url(URL) }
  let source: Source
  public static let `default` = ShaderLibrary.bundle(.main)
  public static func bundle(_ bundle: Bundle) -> ShaderLibrary { ShaderLibrary(source: .bundle(bundle)) }
  init(source: Source) { self.source = source }
  public init(data: Data) { source = .data(data) }
  public init(url: URL) { source = .url(url) }
  public static subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: .default, name: name) }
  public subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: self, name: name) }
}
@dynamicCallable public struct ShaderFunction: Equatable, Sendable {
  public var library: ShaderLibrary, name: String
  public init(library: ShaderLibrary, name: String) { self.library = library; self.name = name }
  public func dynamicallyCall(withArguments args: [Shader.Argument]) -> Shader { Shader(function: self, arguments: args) }
}
public struct Shader: Equatable, Sendable {
  public struct Argument: Equatable, Sendable {
    enum Kind: Equatable, @unchecked Sendable { case floats([Float]), array([Float]), box, color(Color), colors([Color]), image(Image), data(Data) }
    let kind: Kind
    // Apps have the generic ones within them, and call `_float` and so on (imported by what Xcode makes of swift/fixtures/CheckEffects and CheckShaderArguments).
    @inlinable public static func float<T: BinaryFloatingPoint>(_ x: T) -> Argument { _float(Float(x)) }
    @inlinable public static func float2<T: BinaryFloatingPoint>(_ x: T, _ y: T) -> Argument { _float2(Float(x), Float(y)) }
    @inlinable public static func float3<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T) -> Argument { _float3(Float(x), Float(y), Float(z)) }
    @inlinable public static func float4<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T, _ w: T) -> Argument { _float4(Float(x), Float(y), Float(z), Float(w)) }
    public static func _float(_ x: Float) -> Argument { Argument(kind: .floats([x])) }
    public static func _float2(_ x: Float, _ y: Float) -> Argument { Argument(kind: .floats([x, y])) }
    public static func _float3(_ x: Float, _ y: Float, _ z: Float) -> Argument { Argument(kind: .floats([x, y, z])) }
    public static func _float4(_ x: Float, _ y: Float, _ z: Float, _ w: Float) -> Argument { Argument(kind: .floats([x, y, z, w])) }
    public static func float2(_ point: CGPoint) -> Argument { float2(point.x, point.y) }
    public static func float2(_ size: CGSize) -> Argument { float2(size.width, size.height) }
    public static func float2(_ vector: CGVector) -> Argument { float2(vector.dx, vector.dy) }
    public static func floatArray(_ array: [Float]) -> Argument { Argument(kind: .array(array)) }
    public static var boundingRect: Argument { Argument(kind: .box) }
    public static func color(_ color: Color) -> Argument { Argument(kind: .color(color)) }
    public static func colorArray(_ array: [Color]) -> Argument { Argument(kind: .colors(array)) }
    public static func image(_ image: Image) -> Argument { Argument(kind: .image(image)) }
    public static func data(_ data: Data) -> Argument { Argument(kind: .data(data)) }
  }
  public struct UsageType: Hashable, Sendable {
    let name: String
    public static let shapeStyle = UsageType(name: "shapeStyle"), colorEffect = UsageType(name: "colorEffect"), distortionEffect = UsageType(name: "distortionEffect"), layerEffect = UsageType(name: "layerEffect")
  }
  public var function: ShaderFunction, arguments: [Argument], dithersColor = false
  public init(function: ShaderFunction, arguments: [Argument]) { self.function = function; self.arguments = arguments }
  /// Makes it ready now instead of when it is first drawn. An error says what cannot be run.
  public func compile(as type: UsageType) async throws {
    if effect(EnvironmentValues(), type) == nil { throw NSError(domain: "MTLLibraryErrorDomain", code: 3, userInfo: [NSLocalizedDescriptionKey: "The shader \(function.name) cannot be compiled."]) }
  }

  /// What runs it, or nil when it cannot be run, which is said there.
  func effect(_ e: EnvironmentValues, _ use: UsageType, reach: CGSize = .zero) -> NSObject? {
    guard let type = NSClassFromString("ApxShaderEffect") as? NSObject.Type else { _apxGap("the shader \(function.name): there is no Metal"); return nil }
    let library: Any
    switch function.library.source {
    case .bundle(let b):
      guard let p = b.path(forResource: "default", ofType: "metallib") else { _apxGap("the shader \(function.name): there is no default.metallib"); return nil }
      library = p
    case .data(let d): library = d
    case .url(let u): library = u.path
    }
    func numbers(_ c: Color) -> [Float] {   // as the documentation says: premultiplied
      let k = c.box.kind.fill(e).uiColor.resolvedColor(with: e.traits).rgba.map(Float.init)
      return [k[0] * k[3], k[1] * k[3], k[2] * k[3], k[3]]
    }
    func bytes<T>(_ a: [T]) -> Data { a.withUnsafeBytes { Data($0) } }
    let arguments: [Any] = self.arguments.map { a in
      switch a.kind {
      case .floats(let f): return f
      case .array(let f): return [bytes(f), f.count] as [Any]
      case .box: return "box"
      case .color(let c): return numbers(c)
      case .colors(let c): return [bytes(c.flatMap(numbers).map { Float16($0) }), c.count] as [Any]
      case .data(let d): return [d, d.count] as [Any]
      case .image(let i): return i.picture(e)?.cgImage ?? ([Float](repeating: 0, count: 1) as Any)
      }
    }
    let kinds: [UsageType] = [.shapeStyle, .colorEffect, .distortionEffect, .layerEffect]
    let what: [String: Any] = ["library": library, "name": function.name, "kind": kinds.firstIndex(of: use)!, "reach": [Double(reach.width), Double(reach.height)], "arguments": arguments, "dithers": dithersColor]
    return type.perform(NSSelectorFromString("effectWithDescription:"), with: what)?.takeUnretainedValue() as? NSObject
  }
}
/// Paints a place with a shader. UNDOCUMENTED: a clear place where it cannot be run.
private final class _ApxShaderPainter: _ApxDrawingPainter {
  let effect: NSObject?
  init(_ e: NSObject?) { effect = e }
  override func draw(_ c: CGContext, _ box: CGRect, _ t: UITraitCollection) { _ = effect?.perform(NSSelectorFromString("paintIn:box:"), with: c, with: NSValue(cgRect: box)) }
}
extension Shader: ShapeStyle {
  public typealias Resolved = Never
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.other(_ApxShaderPainter(s.effect(e, .shapeStyle))).at(level: level) }
}
extension ShapeStyle where Self == Shader { public static func shader(_ shader: Shader) -> Shader { shader } }

struct _ApxShaderEffectModifier: ViewModifier {
  typealias Body = Never
  let shader: Shader, use: Shader.UsageType, reach: CGSize, isEnabled: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEffect.make(m, c, old, cx) { w, m in w.ui.layer.filters = m.isEnabled ? m.shader.effect(w.context.environment, m.use, reach: m.reach).map { [$0] } : nil }
  }
}
/// UNDOCUMENTED: a change of a shader's arguments in an animation is seen at once.
extension View {
  nonisolated public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some View { modifier(_ApxShaderEffectModifier(shader: shader, use: .colorEffect, reach: .zero, isEnabled: isEnabled)) }
  nonisolated public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View { modifier(_ApxShaderEffectModifier(shader: shader, use: .distortionEffect, reach: maxSampleOffset, isEnabled: isEnabled)) }
  nonisolated public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View { modifier(_ApxShaderEffectModifier(shader: shader, use: .layerEffect, reach: maxSampleOffset, isEnabled: isEnabled)) }
}
extension VisualEffect {
  public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some VisualEffect { _ApxVisual(base: self, step: .shader(shader, .colorEffect, .zero, isEnabled)) }
  public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect { _ApxVisual(base: self, step: .shader(shader, .distortionEffect, maxSampleOffset, isEnabled)) }
  public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect { _ApxVisual(base: self, step: .shader(shader, .layerEffect, maxSampleOffset, isEnabled)) }
}
#endif

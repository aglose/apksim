// Styles beyond one color: gradients, materials, images, shadows, and the system's own.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// A style that can be a view: a gradient, a color.
extension ShapeStyle where Self: View, Body == _ShapeView<Rectangle, Self> {
  public var body: _ShapeView<Rectangle, Self> { _ShapeView(shape: Rectangle(), style: self) }
}

@frozen public struct Gradient: ShapeStyle, Hashable, Sendable {                 // LAYOUT: probed
  @frozen public struct Stop: Hashable, Sendable {                               // LAYOUT: probed
    public var color: Color
    public var location: CGFloat
    @inlinable public init(color: Color, location: CGFloat) { self.color = color; self.location = location }
  }
  public var stops: [Stop]
  @inlinable public init(stops: [Stop]) { self.stops = stops }
  public init(colors: [Color]) { stops = colors.enumerated().map { Stop(color: $1, location: colors.count < 2 ? 0 : CGFloat(Double($0) / Double(colors.count - 1))) } }
  public struct ColorSpace: Hashable, Sendable {
    let isPerceptual: Bool
    public static var device: ColorSpace { ColorSpace(isPerceptual: false) }
    public static var perceptual: ColorSpace { ColorSpace(isPerceptual: true) }
  }
  public func colorSpace(_ space: ColorSpace) -> AnyGradient {
    if !space.isPerceptual || stops.count < 2 { return AnyGradient(self) }
    // The context mixes in sRGB: between two stops there are seven more.
    var out = [stops[0]]
    for (a, b) in zip(stops, stops.dropFirst()) {
      for i in 1 ... 7 { let f = Double(i) / 8; out.append(Stop(color: a.color.mix(with: b.color, by: f, in: space), location: a.location + (b.location - a.location) * CGFloat(f))) }
      out.append(b)
    }
    return AnyGradient(Gradient(stops: out))
  }
  func fill(_ e: EnvironmentValues, _ k: _ApxGradient.Kind, _ level: Int) -> _ApxFill {
    _ApxFill.gradient(_ApxGradient(stops: stops.map { ($0.location, $0.color.box.kind.fill(e)) }, kind: k)).at(level: level)
  }
  /// UNDOCUMENTED for a gradient by itself: from the top to the bottom, as `Color.gradient` is.
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.fill(e, .linear(from: .top, to: .bottom), level) }
}
@frozen public struct AnyGradient: ShapeStyle, Hashable, Sendable {              // LAYOUT: probed
  var gradient: Gradient
  /// For the scales of charts.
  public var _apxGradient: Gradient { gradient }
  public init(_ gradient: Gradient) { self.gradient = gradient }
  public func colorSpace(_ space: Gradient.ColorSpace) -> AnyGradient { gradient.colorSpace(space) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { Gradient._apxFill(s.gradient, e, level: level) }
}
extension Color {
  /// UNDOCUMENTED: how much lighter it begins.
  public var gradient: AnyGradient { AnyGradient(Gradient(colors: [mix(with: .white, by: 0.2, in: .device), self])) }
}

@frozen public struct LinearGradient: ShapeStyle, View, Sendable {               // LAYOUT: probed
  public typealias Body = _ShapeView<Rectangle, LinearGradient>
  var gradient: Gradient
  var startPoint: UnitPoint
  var endPoint: UnitPoint
  nonisolated public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) { self.gradient = gradient; self.startPoint = startPoint; self.endPoint = endPoint }
  nonisolated public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint) }
  nonisolated public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.gradient.fill(e, .linear(from: s.startPoint, to: s.endPoint)._apxSeen(e), level) }
}
@frozen public struct RadialGradient: ShapeStyle, View, Sendable {               // LAYOUT: probed
  public typealias Body = _ShapeView<Rectangle, RadialGradient>
  var gradient: Gradient
  var center: UnitPoint
  var startRadius: CGFloat
  var endRadius: CGFloat
  nonisolated public init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.gradient = gradient; self.center = center; self.startRadius = startRadius; self.endRadius = endRadius }
  nonisolated public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius) }
  nonisolated public init(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.init(gradient: Gradient(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.gradient.fill(e, .radial(center: s.center, from: s.startRadius, to: s.endRadius)._apxSeen(e), level) }
}
@frozen public struct AngularGradient: ShapeStyle, View, Sendable {              // LAYOUT: probed
  public typealias Body = _ShapeView<Rectangle, AngularGradient>
  var gradient: Gradient
  var center: UnitPoint
  var startAngle: Angle
  var endAngle: Angle
  nonisolated public init(gradient: Gradient, center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .zero) { self.gradient = gradient; self.center = center; self.startAngle = startAngle; self.endAngle = endAngle }
  nonisolated public init(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) { self.init(gradient: Gradient(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle) }
  nonisolated public init(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) { self.init(gradient: Gradient(stops: stops), center: center, startAngle: startAngle, endAngle: endAngle) }
  nonisolated public init(gradient: Gradient, center: UnitPoint, angle: Angle = .zero) { self.init(gradient: gradient, center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi)) }
  nonisolated public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) { self.init(gradient: Gradient(colors: colors), center: center, angle: angle) }
  nonisolated public init(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) { self.init(gradient: Gradient(stops: stops), center: center, angle: angle) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.gradient.fill(e, .angular(center: s.center, from: s.startAngle.radians, to: s.endAngle.radians)._apxSeen(e), level) }
}
@frozen public struct EllipticalGradient: ShapeStyle, View, Sendable {           // LAYOUT: probed
  public typealias Body = _ShapeView<Rectangle, EllipticalGradient>
  var gradient: Gradient
  var center: UnitPoint
  var startRadiusFraction: CGFloat
  var endRadiusFraction: CGFloat
  nonisolated public init(gradient: Gradient, center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
    self.gradient = gradient; self.center = center; self.startRadiusFraction = startRadiusFraction; self.endRadiusFraction = endRadiusFraction
  }
  nonisolated public init(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) { self.init(gradient: Gradient(colors: colors), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction) }
  nonisolated public init(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) { self.init(gradient: Gradient(stops: stops), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.gradient.fill(e, .elliptical(center: s.center, from: s.startRadiusFraction, to: s.endRadiusFraction)._apxSeen(e), level) }
}

// MARK: Material

/// A blur of what is behind, under a cover. UNDOCUMENTED: how much of each.
public struct Material: ShapeStyle, Sendable {
  let cover: Double, isActive: Bool
  init(_ c: Double, _ a: Bool = true) { cover = c; isActive = a }
  public static var ultraThin: Material { Material(0.45) }
  public static var thin: Material { Material(0.6) }
  public static var regular: Material { Material(0.72) }
  public static var thick: Material { Material(0.84) }
  public static var ultraThick: Material { Material(0.92) }
  public static var bar: Material { Material(0.8) }
  public func materialActiveAppearance(_ appearance: MaterialActiveAppearance) -> Material { self }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.material(s.cover).at(level: level) }
}
public struct MaterialActiveAppearance: Equatable, Sendable {
  let name: String
  public static var automatic: Self { .init(name: "automatic") }
  public static var active: Self { .init(name: "active") }
  public static var inactive: Self { .init(name: "inactive") }
  public static var matchWindow: Self { .init(name: "matchWindow") }
}

// MARK: The system's

/// What `backgroundStyle(_:)` set, else the color of the window.
@frozen public struct BackgroundStyle: ShapeStyle, Sendable {
  @inlinable public init() {}
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill {
    if let own = e.backgroundStyle { return own.box.fill(e, level) }
    return .native([UIColor.systemBackground, .secondarySystemBackground, .tertiarySystemBackground][min(level, 2)])
  }
}
public struct SelectionShapeStyle: ShapeStyle, Sendable { public init() {}; public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { e.tintStyle.box.fill(e, level) } }
public struct SeparatorShapeStyle: ShapeStyle, Sendable { public init() {}; public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.native(UIColor.separator).at(level: level) } }
@frozen public struct PlaceholderTextShapeStyle: ShapeStyle, Sendable { public init() {}; public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.native(UIColor.placeholderText).at(level: level) } }
@frozen public struct LinkShapeStyle: ShapeStyle, Sendable { public init() {}; public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.native(UIColor.link).at(level: level) } }
@frozen public struct FillShapeStyle: ShapeStyle, Sendable {
  public init() {}
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { .native([UIColor.systemFill, .secondarySystemFill, .tertiarySystemFill, .quaternarySystemFill][min(level, 3)]) }
}
public struct WindowBackgroundShapeStyle: ShapeStyle, Sendable { public init() {}; public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.native(UIColor.systemBackground).at(level: level) } }
extension EnvironmentValues {
  private enum Back {}
  public var backgroundStyle: AnyShapeStyle? { get { self[_ApxKey(Back.self, nil)] } set { self[_ApxKey(Back.self, nil)] = newValue } }
}

// MARK: Styles made of others

@frozen public struct _OpacityShapeStyle<Style: ShapeStyle>: ShapeStyle {        // LAYOUT: probed
  public var style: Style
  public var opacity: Float
  @inlinable public init(style: Style, opacity: Float) { self.style = style; self.opacity = opacity }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { .opacity(Double(s.opacity), Style._apxFill(s.style, e, level: level)) }
}
@frozen public struct _BlendModeShapeStyle<Style: ShapeStyle>: ShapeStyle {      // LAYOUT: guess
  public var style: Style
  public var blendMode: BlendMode
  @inlinable public init(style: Style, blendMode: BlendMode) { self.style = style; self.blendMode = blendMode }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { .blended(s.blendMode.cg.rawValue, Style._apxFill(s.style, e, level: level)) }
}
@frozen public struct _ShadowShapeStyle<Style: ShapeStyle>: ShapeStyle {         // LAYOUT: guess
  public var style: Style
  public var shadowStyle: ShadowStyle
  @inlinable public init(style: Style, shadowStyle: ShadowStyle) { self.style = style; self.shadowStyle = shadowStyle }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill {
    let w = s.shadowStyle
    return .shadowed(_ApxShadow(color: w.color.box.kind.fill(e), radius: w.radius, x: w.x, y: w.y, isInner: w.isInner), Style._apxFill(s.style, e, level: level))
  }
}
public struct ShadowStyle: Equatable, Sendable {
  let color: Color, radius: CGFloat, x: CGFloat, y: CGFloat, isInner: Bool
  public static func drop(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> ShadowStyle { ShadowStyle(color: color, radius: radius, x: x, y: y, isInner: false) }
  public static func inner(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.55), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> ShadowStyle { ShadowStyle(color: color, radius: radius, x: x, y: y, isInner: true) }
}
/// `style.secondary`: a level of a style that is not the foreground.
@frozen public struct HierarchicalShapeStyleModifier<Base: ShapeStyle>: ShapeStyle {  // LAYOUT: guess
  @usableFromInline var base: Base
  @usableFromInline var level: UInt32
  init(_ b: Base, _ l: UInt32) { base = b; level = l }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { Base._apxFill(s.base, e, level: level + Int(s.level)) }
}
@frozen public struct ImagePaint: ShapeStyle {                                   // LAYOUT: probed
  public var image: Image
  public var sourceRect: CGRect
  public var scale: CGFloat
  public init(image: Image, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) { self.image = image; self.sourceRect = sourceRect; self.scale = scale }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill {
    guard let i = s.image.picture(e) else { return .color(red: 0, green: 0, blue: 0, alpha: 0) }
    return _ApxFill.image(_ApxTile(image: i, part: s.sourceRect, scale: s.scale)).at(level: level)
  }
}

extension ShapeStyle {
  @inlinable public func opacity(_ opacity: Double) -> some ShapeStyle { _OpacityShapeStyle(style: self, opacity: Float(opacity)) }
  @inlinable public func blendMode(_ mode: BlendMode) -> some ShapeStyle { _BlendModeShapeStyle(style: self, blendMode: mode) }
  @inlinable public func shadow(_ style: ShadowStyle) -> some ShapeStyle { _ShadowShapeStyle(style: self, shadowStyle: style) }
  public var secondary: some ShapeStyle { HierarchicalShapeStyleModifier(self, 1) }
  public var tertiary: some ShapeStyle { HierarchicalShapeStyleModifier(self, 2) }
  public var quaternary: some ShapeStyle { HierarchicalShapeStyleModifier(self, 3) }
  public var quinary: some ShapeStyle { HierarchicalShapeStyleModifier(self, 4) }
  public func `in`(_ rect: CGRect) -> some ShapeStyle { _ApxAnchoredStyle(style: self, rect: rect) }
}
/// A style that is spread over another rectangle than that of the shape, in the coordinates of that.
struct _ApxAnchoredStyle<Style: ShapeStyle>: ShapeStyle {
  var style: Style, rect: CGRect
  static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { .anchored(s.rect, Style._apxFill(s.style, e, level: level)) }
}

extension ShapeStyle where Self == Material {
  @inlinable public static var ultraThinMaterial: Material { .ultraThin }
  @inlinable public static var thinMaterial: Material { .thin }
  @inlinable public static var regularMaterial: Material { .regular }
  @inlinable public static var thickMaterial: Material { .thick }
  @inlinable public static var ultraThickMaterial: Material { .ultraThick }
  @inlinable public static var bar: Material { .bar }
}
extension ShapeStyle where Self == BackgroundStyle { @inlinable public static var background: BackgroundStyle { BackgroundStyle() } }
extension ShapeStyle where Self == SelectionShapeStyle { @inlinable public static var selection: SelectionShapeStyle { SelectionShapeStyle() } }
extension ShapeStyle where Self == SeparatorShapeStyle { @inlinable public static var separator: SeparatorShapeStyle { SeparatorShapeStyle() } }
extension ShapeStyle where Self == PlaceholderTextShapeStyle { @inlinable public static var placeholder: PlaceholderTextShapeStyle { PlaceholderTextShapeStyle() } }
extension ShapeStyle where Self == LinkShapeStyle { @inlinable public static var link: LinkShapeStyle { LinkShapeStyle() } }
extension ShapeStyle where Self == FillShapeStyle { @inlinable public static var fill: FillShapeStyle { FillShapeStyle() } }
extension ShapeStyle where Self == WindowBackgroundShapeStyle { @inlinable public static var windowBackground: WindowBackgroundShapeStyle { WindowBackgroundShapeStyle() } }
extension ShapeStyle where Self == ImagePaint { @inlinable public static func image(_ image: Image, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) -> ImagePaint { ImagePaint(image: image, sourceRect: sourceRect, scale: scale) } }

// MARK: Blend modes

public enum BlendMode: Hashable, Sendable { case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion, hue, saturation, color, luminosity, sourceAtop, destinationOver, destinationOut, plusDarker, plusLighter }
public enum ColorRenderingMode: Hashable, Sendable { case nonLinear, linear, extendedLinear }
extension BlendMode {
  var cg: CGBlendMode {
    switch self {
    case .normal: .normal
    case .multiply: .multiply
    case .screen: .screen
    case .overlay: .overlay
    case .darken: .darken
    case .lighten: .lighten
    case .colorDodge: .colorDodge
    case .colorBurn: .colorBurn
    case .softLight: .softLight
    case .hardLight: .hardLight
    case .difference: .difference
    case .exclusion: .exclusion
    case .hue: .hue
    case .saturation: .saturation
    case .color: .color
    case .luminosity: .luminosity
    case .sourceAtop: .sourceAtop
    case .destinationOver: .destinationOver
    case .destinationOut: .destinationOut
    case .plusDarker: .plusDarker
    case .plusLighter: .plusLighter
    }
  }
}

// MARK: What a color is

extension Color {
  @frozen public struct Resolved: Hashable, Codable, Sendable {                           // LAYOUT: probed
    public var linearRed: Float, linearGreen: Float, linearBlue: Float, opacity: Float
    public init(colorSpace: RGBColorSpace = .sRGB, red: Float, green: Float, blue: Float, opacity: Float = 1) {
      func f(_ v: Float) -> Float { colorSpace == .sRGBLinear ? v : Float(_apxLinear(Double(v))) }
      linearRed = f(red); linearGreen = f(green); linearBlue = f(blue); self.opacity = opacity
    }
    public var red: Float { get { Float(_apxCurved(Double(linearRed))) } set { linearRed = Float(_apxLinear(Double(newValue))) } }
    public var green: Float { get { Float(_apxCurved(Double(linearGreen))) } set { linearGreen = Float(_apxLinear(Double(newValue))) } }
    public var blue: Float { get { Float(_apxCurved(Double(linearBlue))) } set { linearBlue = Float(_apxLinear(Double(newValue))) } }
    public var cgColor: CGColor { CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(opacity)) }
  }
  public init(_ resolved: Resolved) { self.init(.sRGBLinear, red: Double(resolved.linearRed), green: Double(resolved.linearGreen), blue: Double(resolved.linearBlue), opacity: Double(resolved.opacity)) }
  public func resolve(in environment: EnvironmentValues) -> Resolved {
    let c = box.kind.fill(environment).uiColor.resolvedColor(with: environment.traits).rgba.map(Float.init)
    return Resolved(red: c[0], green: c[1], blue: c[2], opacity: c[3])
  }
  /// Of a color that is the same everywhere.
  public var cgColor: CGColor? {
    switch box.kind {
    case .rgb(let r, let g, let b, let a): return CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    case .native(let c): return (c as! UIColor).cgColor
    default: return nil
    }
  }
  public init(cgColor: CGColor) { self.init(uiColor: UIColor(cgColor: cgColor)) }
  public func mix(with rhs: Color, by fraction: Double, in colorSpace: Gradient.ColorSpace = .perceptual) -> Color { Color(.mix(box.kind, rhs.box.kind, max(0, min(1, fraction)), isPerceptual: colorSpace.isPerceptual)) }
}
extension Color.Resolved: ShapeStyle {
  public typealias Resolved = Never
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { _ApxFill.color(red: Double(s.red), green: Double(s.green), blue: Double(s.blue), alpha: Double(s.opacity)).at(level: level) }
}
extension Color.Resolved: Animatable {
  public var animatableData: AnimatablePair<Float, AnimatablePair<Float, AnimatablePair<Float, Float>>> {
    get { .init(linearRed, .init(linearGreen, .init(linearBlue, opacity))) }
    set { linearRed = newValue.first; linearGreen = newValue.second.first; linearBlue = newValue.second.second.first; opacity = newValue.second.second.second }
  }
}
extension Color.Resolved: CustomStringConvertible {
  public var description: String {
    func h(_ f: Float) -> String { let s = String(Int((max(0, min(1, f)) * 255).rounded()), radix: 16, uppercase: true); return s.count < 2 ? "0" + s : s }
    return "#" + h(red) + h(green) + h(blue) + h(opacity)
  }
}
func _apxLinear(_ v: Double) -> Double { v < 0 ? -_apxLinear(-v) : v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
func _apxCurved(_ v: Double) -> Double { v < 0 ? -_apxCurved(-v) : v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
extension UIColor {
  /// Between two colors as an eye sees them: in Oklab (Björn Ottosson's published matrices). UNDOCUMENTED: which space "perceptual" is.
  func mixedPerceptually(with o: UIColor, by f: Double) -> UIColor {
    func lab(_ c: [Double]) -> [Double] {
      let r = _apxLinear(c[0]), g = _apxLinear(c[1]), b = _apxLinear(c[2])
      let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
      return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s]
    }
    let a = rgba, b = o.rgba, x = lab(a), y = lab(b), z = zip(x, y).map { $0 + ($1 - $0) * f }
    let l = pow(z[0] + 0.3963377774 * z[1] + 0.2158037573 * z[2], 3), m = pow(z[0] - 0.1055613458 * z[1] - 0.0638541728 * z[2], 3), s = pow(z[0] - 0.0894841775 * z[1] - 1.2914855480 * z[2], 3)
    let rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s].map { CGFloat(max(0, min(1, _apxCurved($0)))) }
    return UIColor(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: CGFloat(a[3] + (b[3] - a[3]) * f))
  }
}
extension EnvironmentValues {
  /// For what UIKit resolves outside of a view.
  var traits: UITraitCollection { UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light) }
}
#endif

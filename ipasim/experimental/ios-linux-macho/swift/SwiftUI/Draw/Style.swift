// Colours and the styles that a foreground can have.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

public protocol ShapeStyle: Sendable {
  associatedtype Resolved: ShapeStyle = Never
  func resolve(in environment: EnvironmentValues) -> Resolved
#if !APX_CLIENT
  /// Ours. `level` counts from 0, primary, to 3, quaternary.
  static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill
#endif
}
extension Never: ShapeStyle { public func resolve(in environment: EnvironmentValues) -> Never { fatalError() } }
extension ShapeStyle where Resolved == Never { public func resolve(in environment: EnvironmentValues) -> Never { fatalError("\(Self.self) does not resolve to a style") } }
extension ShapeStyle {
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill {
    if Resolved.self == Never.self { _apxGap("the style \(Self.self)"); return .color(red: 0, green: 0, blue: 0, alpha: 1) }
    return Resolved._apxFill(s.resolve(in: e), e, level: level)
  }
}
extension _ApxFill {
  /// UNDOCUMENTED: how much weaker each level is.
  func at(level: Int) -> _ApxFill { level == 0 ? self : .opacity([1, 0.6, 0.3, 0.18, 0.12][min(level, 4)], self) }
}

@frozen public struct AnyShapeStyle: ShapeStyle, @unchecked Sendable {           // LAYOUT: probed
  @usableFromInline class Box {
    func fill(_ e: EnvironmentValues, _ level: Int) -> _ApxFill { fatalError() }
    func isSame(_ o: Box) -> Bool { false }
    var color: Color? { nil }
  }
  final class Of<S: ShapeStyle>: Box {
    let style: S
    init(_ s: S) { style = s }
    override func fill(_ e: EnvironmentValues, _ level: Int) -> _ApxFill { S._apxFill(style, e, level: level) }
    override func isSame(_ o: Box) -> Bool { (o as? Of<S>).map { _apxSame($0.style, style) } ?? false }
    override var color: Color? { style as? Color }
  }
  let box: Box
  public init<S: ShapeStyle>(_ style: S) { box = (style as? AnyShapeStyle)?.box ?? Of(style) }
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.box.fill(e, level) }
}
extension AnyShapeStyle: _ApxComparable { static func same(_ a: AnyShapeStyle, _ b: AnyShapeStyle) -> Bool { a.box.isSame(b.box) } }

/// A level of the foreground style around it.
@frozen public struct HierarchicalShapeStyle: ShapeStyle, Sendable {              // LAYOUT: probed
  var id: UInt32
  public static let primary = HierarchicalShapeStyle(id: 0)
  public static let secondary = HierarchicalShapeStyle(id: 1)
  public static let tertiary = HierarchicalShapeStyle(id: 2)
  public static let quaternary = HierarchicalShapeStyle(id: 3)
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { e.fill(level: Int(s.id) + level) }
}
@frozen public struct ForegroundStyle: ShapeStyle, Sendable {
  @inlinable public init() {}
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { e.fill(level: level) }
}
public struct TintShapeStyle: ShapeStyle, Sendable {
  public init() {}
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { e.tintStyle.box.fill(e, level) }
}
extension ShapeStyle where Self == HierarchicalShapeStyle {
  @inlinable public static var primary: HierarchicalShapeStyle { .primary }
  @inlinable public static var secondary: HierarchicalShapeStyle { .secondary }
  @inlinable public static var tertiary: HierarchicalShapeStyle { .tertiary }
  @inlinable public static var quaternary: HierarchicalShapeStyle { .quaternary }
}
extension ShapeStyle where Self == ForegroundStyle { @inlinable public static var foreground: ForegroundStyle { ForegroundStyle() } }
extension ShapeStyle where Self == TintShapeStyle { @inlinable public static var tint: TintShapeStyle { TintShapeStyle() } }
extension ShapeStyle where Self == Color {
  @inlinable public static var red: Color { .red }
  @inlinable public static var orange: Color { .orange }
  @inlinable public static var yellow: Color { .yellow }
  @inlinable public static var green: Color { .green }
  @inlinable public static var mint: Color { .mint }
  @inlinable public static var teal: Color { .teal }
  @inlinable public static var cyan: Color { .cyan }
  @inlinable public static var blue: Color { .blue }
  @inlinable public static var indigo: Color { .indigo }
  @inlinable public static var purple: Color { .purple }
  @inlinable public static var pink: Color { .pink }
  @inlinable public static var brown: Color { .brown }
  @inlinable public static var white: Color { .white }
  @inlinable public static var gray: Color { .gray }
  @inlinable public static var black: Color { .black }
  @inlinable public static var clear: Color { .clear }
}

extension EnvironmentValues {
  private enum Foreground {}
  private enum Tint {}
  /// The styles of `foregroundStyle`, primary first; none: the system's label colours.
  var foregroundStyles: [AnyShapeStyle] {
    get { self[_ApxKey(Foreground.self, [])] }
    set { self[_ApxKey(Foreground.self, [])] = newValue }
  }
  public var foregroundColor: Color? {
    get { foregroundStyles.first?.box.color }
    set { foregroundStyles = newValue.map { [AnyShapeStyle($0)] } ?? [] }
  }
  public var tint: AnyShapeStyle? {
    get { self[_ApxKey(Tint.self, nil)] }
    set { self[_ApxKey(Tint.self, nil)] = newValue }
  }
  func fill(level: Int) -> _ApxFill {
    let s = foregroundStyles
    if s.isEmpty { return Color._apxFill(level == 0 ? .primary : .secondary, self, level: max(0, level - 1)) }
    // A style that is made of the foreground looks at the one around it, else it would ask itself.
    var outer = self
    outer.enter(ObjectIdentifier(Foreground.self), [AnyShapeStyle]())
    return level < s.count ? s[level].box.fill(outer, 0) : s[s.count - 1].box.fill(outer, level - s.count + 1)
  }
}

@frozen public struct _ForegroundStyleModifier<Style: ShapeStyle>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var style: Style
  @inlinable public init(style: Style) { self.style = style }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { $0.foregroundStyles = [AnyShapeStyle(m.style)] }
  }
}
@frozen public struct _ForegroundStyleModifier2<S1: ShapeStyle, S2: ShapeStyle>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var primary: S1
  public var secondary: S2
  @inlinable public init(primary: S1, secondary: S2) { self.primary = primary; self.secondary = secondary }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { $0.foregroundStyles = [AnyShapeStyle(m.primary), AnyShapeStyle(m.secondary)] }
  }
}
@frozen public struct _ForegroundStyleModifier3<S1: ShapeStyle, S2: ShapeStyle, S3: ShapeStyle>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var primary: S1
  public var secondary: S2
  public var tertiary: S3
  @inlinable public init(primary: S1, secondary: S2, tertiary: S3) { self.primary = primary; self.secondary = secondary; self.tertiary = tertiary }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { $0.foregroundStyles = [AnyShapeStyle(m.primary), AnyShapeStyle(m.secondary), AnyShapeStyle(m.tertiary)] }
  }
}
extension View {
  @inlinable nonisolated public func foregroundColor(_ color: Color?) -> some View { environment(\.foregroundColor, color) }
  @inlinable nonisolated public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some View { modifier(_ForegroundStyleModifier(style: style)) }
  @inlinable nonisolated public func foregroundStyle<S1: ShapeStyle, S2: ShapeStyle>(_ primary: S1, _ secondary: S2) -> some View { modifier(_ForegroundStyleModifier2(primary: primary, secondary: secondary)) }
  @inlinable nonisolated public func foregroundStyle<S1: ShapeStyle, S2: ShapeStyle, S3: ShapeStyle>(_ primary: S1, _ secondary: S2, _ tertiary: S3) -> some View {
    modifier(_ForegroundStyleModifier3(primary: primary, secondary: secondary, tertiary: tertiary))
  }
}

@frozen public struct Color: Hashable, CustomStringConvertible, @unchecked Sendable {  // LAYOUT: probed
  indirect enum Kind: Hashable {
    case rgb(Double, Double, Double, Double), system(System), native(NSObject), named(String, Bundle?), opacity(Kind, Double), mix(Kind, Kind, Double, isPerceptual: Bool)
  }
  enum System: String { case accent, primary, secondary, red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, white, gray, black, clear }
  @usableFromInline final class Box { let kind: Kind; init(_ k: Kind) { kind = k } }
  let box: Box
  init(_ k: Kind) { box = Box(k) }
  init(_ s: System) { box = Box(.system(s)) }
  public static func == (a: Color, b: Color) -> Bool { a.box === b.box || a.box.kind == b.box.kind }
  public func hash(into hasher: inout Hasher) { hasher.combine(box.kind) }
  public var description: String { if case .system(let s) = box.kind { return s.rawValue }; return "\(box.kind)" }

  public enum RGBColorSpace: Hashable, Sendable { case sRGB, sRGBLinear, displayP3 }
  public init(_ colorSpace: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) {
    // UNDOCUMENTED: Display P3 is shown as if it were sRGB, which is a little less saturated.
    func f(_ v: Double) -> Double { colorSpace == .sRGBLinear ? (v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) : v }
    self.init(.rgb(f(red), f(green), f(blue), opacity))
  }
  public init(_ colorSpace: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) { self.init(colorSpace, red: white, green: white, blue: white, opacity: opacity) }
  public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {
    func f(_ n: Double) -> Double { let k = (n + hue * 6).truncatingRemainder(dividingBy: 6); return brightness - brightness * saturation * max(0, min(k, 4 - k, 1)) }
    self.init(.rgb(f(5), f(3), f(1), opacity))
  }
  public init(_ name: String, bundle: Bundle? = nil) { self.init(.named(name, bundle)) }
  public func opacity(_ opacity: Double) -> Color { Color(.opacity(box.kind, opacity)) }
  public static let accentColor = Color(System.accent)
  public static let primary = Color(System.primary)
  public static let secondary = Color(System.secondary)
  public static let red = Color(System.red)
  public static let orange = Color(System.orange)
  public static let yellow = Color(System.yellow)
  public static let green = Color(System.green)
  public static let mint = Color(System.mint)
  public static let teal = Color(System.teal)
  public static let cyan = Color(System.cyan)
  public static let blue = Color(System.blue)
  public static let indigo = Color(System.indigo)
  public static let purple = Color(System.purple)
  public static let pink = Color(System.pink)
  public static let brown = Color(System.brown)
  public static let white = Color(System.white)
  public static let gray = Color(System.gray)
  public static let black = Color(System.black)
  public static let clear = Color(System.clear)
}
extension Color: ShapeStyle {
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { s.box.kind.fill(e).at(level: level) }
}
extension Color: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxFillNode ?? _ApxFillNode(cx)
    n.context = cx; n.show(_apxFill(v, cx.environment, level: 0)); return n
  }
}
/// A box of a colour, as large as it is let.
final class _ApxFillNode: _ApxLeaf<_ApxView> {
#if canImport(UIKit)
  init(_ cx: _ApxContext) { super.init(_ApxColorView(), cx) }
#else
  init(_ cx: _ApxContext) { super.init(_ApxView(), cx) }
#endif
  override func measure(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() }
  func show(_ f: _ApxFill) {
#if canImport(UIKit)
    fade(0, to: f, traits: context.environment.traits) { [unowned self] c in ui.backgroundColor = c }
#else
    ui.text = "#"
#endif
  }
}

#if canImport(UIKit)
/// What is clear lets touches through.
final class _ApxColorView: UIView {
  override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { (backgroundColor?.cgColor.alpha ?? 0) > 0 ? super.hitTest(p, with: e) : nil }
}
extension Color {
  public init(_ color: UIColor) { self.init(.native(color)) }
  public init(uiColor: UIColor) { self.init(.native(uiColor)) }
}
extension Color.Kind {
  func fill(_ e: EnvironmentValues) -> _ApxFill {
    switch self {
    case .rgb(let r, let g, let b, let a): return .color(red: r, green: g, blue: b, alpha: a)
    case .native(let c): return _ApxFill.native(c).inScheme(e.ownScheme)
    case .mix(let a, let b, let f, let perceptual):
      let x = a.fill(e).uiColor, y = b.fill(e).uiColor
      return .native(UIColor { t in
        let x = x.resolvedColor(with: t), y = y.resolvedColor(with: t)
        return perceptual ? x.mixedPerceptually(with: y, by: f) : x.mixed(with: y, by: f)
      })
    case .opacity(let k, let o): return .opacity(o, k.fill(e))
    case .named(let n, let b):
      if let c = UIColor(named: n, in: b, compatibleWith: nil) { return _ApxFill.native(c).inScheme(e.ownScheme) }
      _apxGap("the color \(n), which is not in the bundle"); return .color(red: 0, green: 0, blue: 0, alpha: 1)
    case .system(let s):
      if s == .accent, let c = e.accentColor, c != .accentColor { return c.box.kind.fill(e) }
      return _ApxFill.native(s.uiColor).inScheme(e.ownScheme)
    }
  }
}
extension Color.System {
  var uiColor: UIColor {
    switch self {
    case .accent: return UIColor(named: "AccentColor") ?? .systemBlue
    case .primary: return .label
    case .secondary: return .secondaryLabel
    case .red: return .systemRed
    case .orange: return .systemOrange
    case .yellow: return .systemYellow
    case .green: return .systemGreen
    case .mint: return .systemMint
    case .teal: return .systemTeal
    case .cyan: return .systemCyan
    case .blue: return .systemBlue
    case .indigo: return .systemIndigo
    case .purple: return .systemPurple
    case .pink: return .systemPink
    case .brown: return .systemBrown
    case .white: return .white
    case .gray: return .systemGray
    case .black: return .black
    case .clear: return .clear
    }
  }
}
#else
extension Color.Kind {
  func fill(_ e: EnvironmentValues) -> _ApxFill {
    switch self {
    case .rgb(let r, let g, let b, let a): return .color(red: r, green: g, blue: b, alpha: a)
    case .native(let c): return .native(c)
    case .mix(let a, let b, let f, _): return (f < 0.5 ? a : b).fill(e)
    case .opacity(let k, let o): return .opacity(o, k.fill(e))
    case .named(let n, _): return .native(n as NSString)
    case .system(let s):
      if s == .accent, let c = e.accentColor, c != .accentColor { return c.box.kind.fill(e) }
      return .native(s.rawValue as NSString)
    }
  }
}
#endif

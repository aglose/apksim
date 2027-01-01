// Fonts: what was asked for, and the UIFont it becomes in an environment.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import CoreText
import UIKit
#endif

@frozen public struct Font: Hashable, @unchecked Sendable {                      // LAYOUT: probed
  /// What is known of a font when it is shown.
  struct Look: Hashable { var size: CGFloat, weight: Weight = .regular, italic = false, design = Design.default, name: String? = nil, monospacedDigits = false, style: TextStyle? = nil, native: NSObject? = nil, width: Width? = nil, isFixed = false, monospaced = false, caps: Caps? = nil, factor: CGFloat = 1, leading: CGFloat = 0 }
  enum Caps { case small, lowercase, uppercase }
  indirect enum Kind: Hashable {
    case style(TextStyle, Design?, Weight?), system(CGFloat, Weight?, Design?), custom(String, CGFloat, TextStyle?), native(NSObject)
    case weight(Kind, Weight), italic(Kind, Bool), monospacedDigits(Kind), monospaced(Kind, Bool), width(Kind, Width), leading(Kind, Leading), caps(Kind, Caps?), sized(Kind, CGFloat), scaled(Kind, CGFloat)
  }
  @usableFromInline final class Box { let kind: Kind; init(_ k: Kind) { kind = k } }
  let box: Box
  init(_ k: Kind) { box = Box(k) }
  public static func == (a: Font, b: Font) -> Bool { a.box === b.box || a.box.kind == b.box.kind }
  public func hash(into hasher: inout Hasher) { hasher.combine(box.kind) }

  public enum TextStyle: CaseIterable, Sendable { case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2 }
  public enum Design: Hashable, Sendable { case `default`, serif, rounded, monospaced }
  @frozen public struct Weight: Hashable, Sendable {                             // LAYOUT: probed
    var value: CGFloat
    // The numbers of UIFont.Weight.
    public static let ultraLight = Weight(value: -0.8)
    public static let thin = Weight(value: -0.6)
    public static let light = Weight(value: -0.4)
    public static let regular = Weight(value: 0)
    public static let medium = Weight(value: 0.23)
    public static let semibold = Weight(value: 0.3)
    public static let bold = Weight(value: 0.4)
    public static let heavy = Weight(value: 0.56)
    public static let black = Weight(value: 0.62)
  }
  public enum Leading: Hashable, Sendable { case standard, tight, loose }
  public struct Width: Hashable, Sendable {
    public var value: CGFloat
    public init(_ value: CGFloat) { self.value = value }
    public static let compressed = Width(-0.2)
    public static let condensed = Width(-0.1)
    public static let standard = Width(0)
    public static let expanded = Width(0.2)
  }
  public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font { Font(.style(style, design, weight)) }
  @_disfavoredOverload public static func system(_ style: TextStyle, design: Design = .default) -> Font { Font(.style(style, design, nil)) }
  public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font { Font(.system(size, weight, design)) }
  @_disfavoredOverload public static func system(size: CGFloat, weight: Weight = .regular, design: Design = .default) -> Font { Font(.system(size, weight, design)) }
  public static func custom(_ name: String, size: CGFloat) -> Font { Font(.custom(name, size, .body)) }
  public static func custom(_ name: String, size: CGFloat, relativeTo textStyle: TextStyle) -> Font { Font(.custom(name, size, textStyle)) }
  public static func custom(_ name: String, fixedSize: CGFloat) -> Font { Font(.custom(name, fixedSize, nil)) }
  public static let largeTitle = system(.largeTitle)
  public static let title = system(.title)
  public static let title2 = system(.title2)
  public static let title3 = system(.title3)
  public static let headline = system(.headline)
  public static let subheadline = system(.subheadline)
  public static let body = system(.body)
  public static let callout = system(.callout)
  public static let footnote = system(.footnote)
  public static let caption = system(.caption)
  public static let caption2 = system(.caption2)
  public func weight(_ weight: Weight) -> Font { Font(.weight(box.kind, weight)) }
  public func width(_ width: Width) -> Font { Font(.width(box.kind, width)) }
  public func bold() -> Font { weight(.bold) }
  public func bold(_ isActive: Bool) -> Font { weight(isActive ? .bold : .regular) }
  public func italic() -> Font { italic(true) }
  public func italic(_ isActive: Bool) -> Font { Font(.italic(box.kind, isActive)) }
  public func monospacedDigit() -> Font { Font(.monospacedDigits(box.kind)) }
  public func monospaced() -> Font { monospaced(true) }
  public func monospaced(_ isActive: Bool) -> Font { Font(.monospaced(box.kind, isActive)) }
  public func leading(_ leading: Leading) -> Font { Font(.leading(box.kind, leading)) }
  public func smallCaps() -> Font { Font(.caps(box.kind, .small)) }
  public func lowercaseSmallCaps() -> Font { Font(.caps(box.kind, .lowercase)) }
  public func uppercaseSmallCaps() -> Font { Font(.caps(box.kind, .uppercase)) }
  public func smallCaps(_ isActive: Bool) -> Font { Font(.caps(box.kind, isActive ? .small : nil)) }
  public func lowercaseSmallCaps(_ isActive: Bool) -> Font { Font(.caps(box.kind, isActive ? .lowercase : nil)) }
  public func uppercaseSmallCaps(_ isActive: Bool) -> Font { Font(.caps(box.kind, isActive ? .uppercase : nil)) }
  /// UNDOCUMENTED: the size no longer follows the one that the user chose.
  public func pointSize(_ size: CGFloat) -> Font { Font(.sized(box.kind, size)) }
  public func scaled(by factor: CGFloat) -> Font { Font(.scaled(box.kind, factor)) }

  var look: Look { Font.look(box.kind) }
  private static func look(_ k: Kind) -> Look {
    var l: Look
    switch k {
    case .style(let s, let d, let w): l = Look(size: s.size, weight: w ?? (s == .headline ? .semibold : .regular), design: d ?? .default, style: s)
    case .system(let s, let w, let d): l = Look(size: s, weight: w ?? .regular, design: d ?? .default)
    case .custom(let n, let s, let r): l = Look(size: s, name: n, style: r); l.isFixed = r == nil
    case .native(let f): l = Look(size: 0, native: f)
    case .weight(let k, let w): l = look(k); l.weight = w
    case .italic(let k, let on): l = look(k); l.italic = on
    case .monospacedDigits(let k): l = look(k); l.monospacedDigits = true
    case .monospaced(let k, let on): l = look(k); l.monospaced = on
    case .width(let k, let w): l = look(k); l.width = w
    case .leading(let k, let s): l = look(k); l.leading = s == .tight ? -2 : s == .loose ? 2 : 0     // two points for a phone, by the Human Interface Guidelines
    case .caps(let k, let c): l = look(k); l.caps = c
    case .sized(let k, let s): l = look(k); l.size = s; l.style = nil; l.isFixed = true; l.factor = 1
    case .scaled(let k, let f): l = look(k); l.factor *= f
    }
    return l
  }
}
extension Font.TextStyle {
  /// The sizes at the default setting, from the Human Interface Guidelines.
  var size: CGFloat {
    switch self {
    case .largeTitle: return 34
    case .title: return 28
    case .title2: return 22
    case .title3: return 20
    case .headline, .body: return 17
    case .callout: return 16
    case .subheadline: return 15
    case .footnote: return 13
    case .caption: return 12
    case .caption2: return 11
    }
  }
}
extension EnvironmentValues {
  private enum FontTag {}
  public var font: Font? {
    get { self[_ApxKey(FontTag.self, nil)] }
    set { self[_ApxKey(FontTag.self, nil)] = newValue }
  }
}
extension View {
  @inlinable nonisolated public func font(_ font: Font?) -> some View { environment(\.font, font) }
}

#if canImport(UIKit)
extension Font { public init(_ font: UIFont) { self.init(.native(font)) } }
extension Font.TextStyle {
  var native: UIFont.TextStyle {
    switch self {
    case .largeTitle: return .largeTitle
    case .title: return .title1
    case .title2: return .title2
    case .title3: return .title3
    case .headline: return .headline
    case .body: return .body
    case .callout: return .callout
    case .subheadline: return .subheadline
    case .footnote: return .footnote
    case .caption: return .caption1
    case .caption2: return .caption2
    }
  }
}
extension DynamicTypeSize {
  var category: UIContentSizeCategory {
    [.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
     .accessibilityExtraExtraExtraLarge][DynamicTypeSize.allCases.firstIndex(of: self)!]
  }
}
extension Font.Look {
  func uiFont(_ t: DynamicTypeSize) -> UIFont {
    if let native {
      // An app's own UIFont, with what modifiers of the text add to it.
      var f = native as! UIFont
      if isFixed || factor != 1 { f = f.withSize((isFixed ? size : f.pointSize) * factor) }
      var traits = f.fontDescriptor.symbolicTraits
      if weight.value >= Font.Weight.semibold.value { traits.insert(.traitBold) }
      if italic { traits.insert(.traitItalic) }
      if traits == f.fontDescriptor.symbolicTraits { return f }
      return f.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: f.pointSize) } ?? f
    }
    let traits = UITraitCollection(preferredContentSizeCategory: t.category)
    // A text style follows the size that the user chose; an app's font in proportion to one.
    let usual = isFixed ? size : name != nil ? UIFontMetrics(forTextStyle: (style ?? .body).native).scaledValue(forValue: size, compatibleWith: traits)
      : style.map { UIFont.preferredFont(forTextStyle: $0.native, compatibleWith: traits).pointSize } ?? size, size = usual * factor
    let weight = UIFont.Weight(rawValue: weight.value)
    var f: UIFont
    if let name {
      if let c = UIFont(name: name, size: size) {
        f = c
        if self.weight.value >= Font.Weight.semibold.value, let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitBold)) { f = UIFont(descriptor: d, size: size) }
      } else { _apxGap("the font \(name), which is not there"); f = .systemFont(ofSize: size, weight: weight) }
    } else if design == .monospaced || monospaced { f = .monospacedSystemFont(ofSize: size, weight: weight) }
    else if let width, width != .standard { f = .systemFont(ofSize: size, weight: weight, width: UIFont.Width(rawValue: width.value)) }
    else if monospacedDigits { f = .monospacedDigitSystemFont(ofSize: size, weight: weight) }
    else { f = .systemFont(ofSize: size, weight: weight) }
    if design == .rounded || design == .serif {
      if let d = f.fontDescriptor.withDesign(design == .serif ? .serif : .rounded) { f = UIFont(descriptor: d, size: size) }
    }
    if italic, let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)) { f = UIFont(descriptor: d, size: size) }
    return f
  }
}
extension Font {
  /// UNDOCUMENTED: a CTFont and a UIFont are the same object to Apple's frameworks; here it is one of the same name and size.
  public init(_ font: CTFont) {
    let name = CTFontCopyPostScriptName(font) as String, size = CTFontGetSize(font)
    self.init(UIFont(name: name, size: size) ?? .systemFont(ofSize: size))
  }
}
@propertyWrapper public struct ScaledMetric<Value: BinaryFloatingPoint>: DynamicProperty {
  var value: Value, style: Font.TextStyle, size: DynamicTypeSize?
  public init(wrappedValue: Value) { value = wrappedValue; style = .body }
  public init(wrappedValue: Value, relativeTo textStyle: Font.TextStyle) { value = wrappedValue; style = textStyle }
  public var wrappedValue: Value {
    guard let size, size != .large else { return value }
    return Value(UIFontMetrics(forTextStyle: style.native).scaledValue(forValue: CGFloat(value), compatibleWith: UITraitCollection(preferredContentSizeCategory: size.category)))
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { size = o.context.environment.dynamicTypeSize }
}
#endif

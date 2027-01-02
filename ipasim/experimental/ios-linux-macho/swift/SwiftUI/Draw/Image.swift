// Image: a symbol, a picture of the app, a UIImage, one that is drawn.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

@frozen public struct Image: Equatable {                                         // LAYOUT: probed
  indirect enum Kind: Equatable { case system(String, value: Double? = nil), named(String, Bundle?), native(NSObject), drawn(NSObject) }
  /// What the modifiers of an Image itself say.
  struct Look: Equatable {
    var isResizable = false, caps = EdgeInsets(), tiles = false, mode: TemplateRenderingMode?, interpolation: Interpolation?, isAntialiased: Bool?, symbolMode: SymbolRenderingMode.Kind?, variableMode: SymbolVariableValueMode?
    var label: Text?, isDecorative = false
  }
  @usableFromInline final class Box { let kind: Kind, look: Look; init(_ k: Kind, _ l: Look) { kind = k; look = l } }
  let box: Box
  init(_ k: Kind, _ l: Look = Look()) { box = Box(k, l) }
  func with(_ f: (inout Look) -> Void) -> Image { var l = box.look; f(&l); return Image(box.kind, l) }
  public static func == (a: Image, b: Image) -> Bool { a.box === b.box || a.box.kind == b.box.kind && a.box.look == b.box.look }
  public init(systemName: String) { self.init(.system(systemName)) }
  public init(systemName: String, variableValue: Double?) { self.init(.system(systemName, value: variableValue)) }
  public init(_ name: String, bundle: Bundle? = nil) { self.init(.named(name, bundle)) }
  public init(_ name: String, bundle: Bundle? = nil, label: Text) { var l = Look(); l.label = label; self.init(.named(name, bundle), l) }
  public init(_ name: String, variableValue: Double?, bundle: Bundle? = nil) { self.init(name, bundle: bundle) }
  public init(decorative name: String, bundle: Bundle? = nil) { var l = Look(); l.isDecorative = true; self.init(.named(name, bundle), l) }

  public enum ResizingMode: Hashable, Sendable { case tile, stretch }
  public enum Interpolation: Hashable, Sendable { case none, low, medium, high }
  public enum TemplateRenderingMode: Hashable, Sendable { case template, original }
  @frozen public enum Orientation: UInt8, CaseIterable, Hashable, Sendable { case up, upMirrored, down, downMirrored, left, leftMirrored, right, rightMirrored }

  public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image { with { $0.isResizable = true; $0.caps = capInsets; $0.tiles = resizingMode == .tile } }
  public func renderingMode(_ renderingMode: TemplateRenderingMode?) -> Image { with { $0.mode = renderingMode } }
  public func interpolation(_ interpolation: Interpolation) -> Image { with { $0.interpolation = interpolation } }
  public func antialiased(_ isAntialiased: Bool) -> Image { with { $0.isAntialiased = isAntialiased } }
  public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> Image { with { $0.symbolMode = mode?.kind } }
}
public struct SymbolVariableValueMode: Equatable, Sendable {
  let n: Int
  public static let color = SymbolVariableValueMode(n: 0), draw = SymbolVariableValueMode(n: 1)
}
public struct SymbolRenderingMode: Sendable {
  enum Kind { case monochrome, hierarchical, palette, multicolor }
  let kind: Kind
  public static let monochrome = SymbolRenderingMode(kind: .monochrome)
  public static let hierarchical = SymbolRenderingMode(kind: .hierarchical)
  public static let palette = SymbolRenderingMode(kind: .palette)
  public static let multicolor = SymbolRenderingMode(kind: .multicolor)
}
public struct SymbolVariants: Hashable, Sendable {
  /// circle, square, rectangle; then fill, then slash, as the names of the symbols have them.
  var shape: String?, isFilled = false, isSlashed = false
  public static let none = SymbolVariants()
  public static let circle = SymbolVariants(shape: "circle")
  public static let square = SymbolVariants(shape: "square")
  public static let rectangle = SymbolVariants(shape: "rectangle")
  public static let fill = SymbolVariants(isFilled: true)
  public static let slash = SymbolVariants(isSlashed: true)
  init(shape: String? = nil, isFilled: Bool = false, isSlashed: Bool = false) { self.shape = shape; self.isFilled = isFilled; self.isSlashed = isSlashed }
  private func with(_ f: (inout SymbolVariants) -> Void) -> SymbolVariants { var v = self; f(&v); return v }
  public var circle: SymbolVariants { with { $0.shape = "circle" } }
  public var square: SymbolVariants { with { $0.shape = "square" } }
  public var rectangle: SymbolVariants { with { $0.shape = "rectangle" } }
  public var fill: SymbolVariants { with { $0.isFilled = true } }
  public var slash: SymbolVariants { with { $0.isSlashed = true } }
  public func contains(_ other: SymbolVariants) -> Bool { (other.shape == nil || other.shape == shape) && (!other.isFilled || isFilled) && (!other.isSlashed || isSlashed) }
  /// The names to try, the nearest first: not each symbol has each variant.
  func names(_ n: String) -> [String] {
    var all: [String] = []
    let has = { (s: String) in n.split(separator: ".").contains(Substring(s)) }
    for s in Set([shape, nil]) where s == nil || !has(s!) {
      for f in Set([isFilled, false]) { for l in Set([isSlashed, false]) {
        all.append(n + (s.map { "." + $0 } ?? "") + (l && !has("slash") ? ".slash" : "") + (f && !has("fill") ? ".fill" : ""))
      } }
    }
    return Set(all).sorted { ($0.count, $0) > ($1.count, $1) }
  }
}
extension EnvironmentValues {
  private enum Mode {}
  private enum Variants {}
  public var symbolRenderingMode: SymbolRenderingMode? { get { self[_ApxKey(Mode.self, nil)] } set { self[_ApxKey(Mode.self, nil)] = newValue } }
  public var symbolVariants: SymbolVariants { get { self[_ApxKey(Variants.self, .none)] } set { self[_ApxKey(Variants.self, .none)] = newValue } }
}
extension View {
  @inlinable nonisolated public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> some View { environment(\.symbolRenderingMode, mode) }
  /// What is set further in is added to it.
  nonisolated public func symbolVariant(_ variant: SymbolVariants) -> some View {
    transformEnvironment(\.symbolVariants) { v in
      if variant == .none { v = .none; return }
      v = SymbolVariants(shape: variant.shape ?? v.shape, isFilled: variant.isFilled || v.isFilled, isSlashed: variant.isSlashed || v.isSlashed)
    }
  }
}
extension Image: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxImageNode ?? _ApxImageNode(cx)
    if n === old, n.context.same(cx), n.image == v { return n }
    n.context = cx; n.image = v; n.show(v); return n
  }
}

#if canImport(UIKit)
extension Image {
  public init(uiImage: UIImage) { self.init(.native(uiImage)) }
  public init(_ cgImage: CGImage, scale: CGFloat, orientation: Orientation = .up, label: Text) { self = Image(decorative: cgImage, scale: scale, orientation: orientation).with { $0.label = label; $0.isDecorative = false } }
  public init(decorative cgImage: CGImage, scale: CGFloat, orientation: Orientation = .up) {
    let o: UIImage.Orientation = switch orientation { case .up: .up; case .upMirrored: .upMirrored; case .down: .down; case .downMirrored: .downMirrored; case .left: .left; case .leftMirrored: .leftMirrored; case .right: .right; case .rightMirrored: .rightMirrored }
    self = Image(uiImage: UIImage(cgImage: cgImage, scale: scale, orientation: o)).with { $0.isDecorative = true }
  }
  var isSymbol: Bool { if case .system = box.kind { return true }; return false }

  /// What it is at a place, `larger` than the text there. Says what is not there.
  func picture(_ e: EnvironmentValues, larger: CGFloat = 1) -> UIImage? {
    var i: UIImage?, what = ""
    switch box.kind {
    case .native(let o): i = (o as! UIImage)
    case .drawn(let d): i = (d as! _ApxDrawing).make(e)
    case .named(let n, let b): i = UIImage(named: n, in: b, with: nil); what = "the image \(n), which is not in the bundle"
    case .system(let n, let value):
      // As large as the text that it stands beside.
      var c = UIImage.SymbolConfiguration(font: _ApxTextLook(e).uiFont, scale: e.imageScale.symbolScale)
      if larger != 1 { let f = _ApxTextLook(e).uiFont; c = UIImage.SymbolConfiguration(font: f.withSize(f.pointSize * larger), scale: e.imageScale.symbolScale) }
      // Several styles for the foreground are a palette by themselves.
      let mode = box.look.symbolMode ?? e.symbolRenderingMode?.kind ?? (e.foregroundStyles.count > 1 ? .palette : nil)
      switch mode {
      case .hierarchical: c = c.applying(UIImage.SymbolConfiguration(hierarchicalColor: e.fill(level: 0).uiColor))
      case .palette: c = c.applying(UIImage.SymbolConfiguration(paletteColors: (0 ..< max(1, min(3, e.foregroundStyles.count))).map { e.fill(level: $0).uiColor }))
      case .multicolor: c = c.applying(UIImage.SymbolConfiguration.configurationPreferringMulticolor())
      case .monochrome, nil: break
      }
      for name in e.symbolVariants == .none ? [n] : e.symbolVariants.names(n) { i = UIImage(_apxSystemName: name, variableValue: value.map { min(max($0, 0), 1) } ?? -1, how: (box.look.variableMode ?? e.symbolVariableValueMode) == .draw ? 5 : 0, configuration: c); if i != nil { break } }
      what = "the symbol \(n)"
    }
    if i == nil { _apxGap(what) }
    switch box.look.mode {
    case .template: i = i?.withRenderingMode(.alwaysTemplate)
    case .original: i = i?.withRenderingMode(.alwaysOriginal)
    case nil: break
    }
    return i
  }
}
extension UIImage { var isTinted: Bool { renderingMode == .alwaysTemplate || (isSymbolImage && renderingMode == .automatic) } }

final class _ApxImageNode: _ApxLeaf<_ApxImageView> {
  var image: Image?
  private var plain: UIImage?
  private(set) var last: Image?
  init(_ cx: _ApxContext) { super.init(_ApxImageView(), cx) }
  func show(_ v: Image) {
    let e = context.environment, look = v.box.look
    if let last, last != v { content(of: ui) }
    last = v
    plain = v.picture(e)
    let fill = ForegroundStyle._apxFill(ForegroundStyle(), e, level: 0)
    if e.isCovered { ui.image = nil; ui.covered = true } else {
      ui.covered = false
      // UIImage stretches one without any caps, whatever its mode: so a tiled one has next to none.
      ui.image = !look.isResizable ? plain : v.isSymbol ? plain : plain?.resizableImage(withCapInsets: UIEdgeInsets(top: look.caps.top + (look.tiles ? 1e-7 : 0), left: look.caps.leading, bottom: look.caps.bottom, right: look.caps.trailing), resizingMode: look.tiles ? .tile : .stretch)
    }
    ui.contentMode = .scaleToFill
    ui.fill = fill.solid == nil && plain?.isTinted == true ? fill : nil
    ui.tintColor = fill.solid ?? (ui.fill == nil ? .label : .black)
    ui.layer.magnificationFilter = look.interpolation == Image.Interpolation.none ? .nearest : .linear
    ui.isAccessibilityElement = !look.isDecorative
    ui.accessibilityLabel = look.isDecorative ? nil : look.label?.string(e) ?? v.name
    if v.isSymbol { _ = motion.show(e.symbolEffects, on: ui) }  // with the image in its place: some effects light up its layers
    // An effect that makes the symbol larger does not take more room.
    if v.isSymbol, motion.larger != 1, !look.isResizable, !e.isCovered { ui.image = v.picture(e, larger: motion.larger); ui.contentMode = .center }
    // One that is stretched gets its outline with its place.
    let insets = v.isSymbol && !look.isResizable ? plain?.alignmentRectInsets : nil
    let now = Sized(size: plain?.size ?? .zero, line: plain?.baselineOffsetFromBottom, isResizable: look.isResizable,
                    left: insets?.left ?? 0, right: insets?.right ?? 0)
    if now != sized || v.isSymbol && look.isResizable { sized = now; sizeChanged() }
  }
  private struct Sized: Equatable {
    var size: CGSize, line: CGFloat?, isResizable: Bool, left: CGFloat, right: CGFloat
    // Layout uses the alignment rect. Paint the full image, including asymmetric overhangs.
    var aligned: CGSize { CGSize(width: max(0, size.width - left - right), height: size.height) }
    func frame(_ r: CGRect) -> CGRect {
      CGRect(x: r.minX - left, y: r.minY, width: r.width + left + right, height: r.height)
    }
  }
  private var sized: Sized?
  private var motion = _ApxSymbolMotion()
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let own = sized?.aligned ?? .zero
    return image?.box.look.isResizable == true ? CGSize(width: p.width ?? own.width, height: p.height ?? own.height) : own
  }
  /// A symbol stands on the line of a text beside it; what is made larger, or is no symbol, on its lower edge.
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    guard case .vertical(let id) = k, id == VerticalAlignment.FirstBaseline.self || id == VerticalAlignment.LastBaseline.self,
      let image, image.isSymbol, !image.box.look.isResizable, let plain else { return nil }
    return d.height - plain.baselineOffsetFromBottom
  }
  override func arrange(_ r: CGRect) {
    super.arrange(sized?.frame(r) ?? r)
    // A symbol is an outline: drawn as large as it is shown.
    if let image, image.isSymbol, image.box.look.isResizable, let plain, plain.size.height > 0, r.width > 0, r.height > 0, !ui.covered {
      let k = max(r.width / plain.size.width, r.height / plain.size.height)
      if k < 0.99 || k > 1.01 { ui.image = image.picture(context.environment, larger: min(k, 40)) }
    }
  }
}
extension Image {
  /// For who does not see it. UNDOCUMENTED: that of a symbol is its name, with spaces.
  fileprivate var name: String? {
    switch box.kind {
    case .system(let n, _): return n.replacingOccurrences(of: ".", with: " ")
    case .named(let n, _): return n
    case .native: return nil
    case .drawn(let d): return (d as! _ApxDrawing).label?.string(EnvironmentValues())
    }
  }
}
final class _ApxImageView: UIImageView {
  /// A style that is more than one color: painted through the image.
  var fill: _ApxFill? { didSet { if fill != nil || oldValue != nil { retouch() } } }
  /// For a placeholder: a gray block in place of the picture.
  var covered = false { didSet { if covered != oldValue { backgroundColor = covered ? .apxPlaceholder : nil; layer.cornerRadius = covered ? 3 : 0 } } }
  private var painted: UIImageView?, size = CGSize.zero
  override func layoutSubviews() { super.layoutSubviews(); if fill != nil, size != bounds.size { retouch() } }
  private func retouch() {
    size = bounds.size
    guard let fill, let image, size.width > 0, size.height > 0 else { painted?.removeFromSuperview(); painted = nil; return }
    let box = CGRect(origin: .zero, size: size), t = traitCollection
    let over = painted ?? { let v = UIImageView(); addSubview(v); painted = v; return v }()
    over.frame = box
    over.image = UIGraphicsImageRenderer(size: size).image { r in
      let c = r.cgContext
      image.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: box)
      c.setBlendMode(.sourceIn); c.beginTransparencyLayer(auxiliaryInfo: nil); c.setBlendMode(.normal)
      fill.paint(CGPath(rect: box, transform: nil), nil, FillStyle(), in: c, box: box, t)
      c.endTransparencyLayer()
    }
    tintColor = .clear
  }
}
extension UIColor { static let apxPlaceholder = UIColor.label.withAlphaComponent(0.16) }
#else
final class _ApxImageNode: _ApxLeaf<_ApxView> {
  var image: Image?
  init(_ cx: _ApxContext) { super.init(_ApxView(), cx) }
  func show(_ i: Image) { if case .system(let n, _) = i.box.kind { ui.text = "<\(n)>" }; sizeChanged() }
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: 1, height: 1) }
}
#endif

extension Image {
  public struct DynamicRange: Hashable, Sendable {
    let level: Int
    public static let standard = DynamicRange(level: 0), constrainedHigh = DynamicRange(level: 1), high = DynamicRange(level: 2)
  }
  public func allowedDynamicRange(_ range: DynamicRange?) -> Image { if (range?.level ?? 0) > 0 { _apxGap("Image.allowedDynamicRange: the screen has the standard range") }; return self }
}
extension View {
  nonisolated public func allowedDynamicRange(_ range: Image.DynamicRange?) -> some View { environment(\.allowedDynamicRange, range) }
}
extension EnvironmentValues {
  private enum RangeTag {}
  public var allowedDynamicRange: Image.DynamicRange? {
    get { self[_ApxKey(RangeTag.self, nil)] }
    set { if (newValue?.level ?? 0) > 0 { _apxGap("allowedDynamicRange: the screen has the standard range") }; self[_ApxKey(RangeTag.self, nil)] = newValue }
  }
}

// Canvas and what it is drawn with; pictures made of views.
#if canImport(UIKit)
import Combine
import CoreGraphics
import Foundation
import Observation
import QuartzCore
import UIKit

public struct Canvas<Symbols: View>: View {
  public typealias Body = Never
  public var symbols: Symbols
  public var renderer: (inout GraphicsContext, CGSize) -> Void
  public var isOpaque: Bool
  public var colorMode: ColorRenderingMode
  public var rendersAsynchronously: Bool
  nonisolated public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void, @ViewBuilder symbols: () -> Symbols) {
    self.symbols = symbols(); self.renderer = renderer; isOpaque = opaque; self.colorMode = colorMode; self.rendersAsynchronously = rendersAsynchronously
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxCanvasNode ?? _ApxCanvasNode(cx)
    n.context = cx; n.renderer = v.renderer; n.ui.isOpaque = v.isOpaque
    n.symbols.context = cx
    n.symbols.only(_ApxLayoutView(layout: _ApxSymbolLayout(), content: v.symbols), cx)
    n.ui.setNeedsDisplay(); return n
  }
}
extension Canvas where Symbols == EmptyView {
  nonisolated public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void) {
    self.init(opaque: opaque, colorMode: colorMode, rendersAsynchronously: rendersAsynchronously, renderer: renderer) { EmptyView() }
  }
}
/// Each at its own size, beside no other.
struct _ApxSymbolLayout: Layout {
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { .zero }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { for v in s { v.place(at: .zero, proposal: .unspecified) } }
}
/// Holds views that are drawn somewhere, not shown.
final class _ApxUnseen: _ApxNode {
  let ui = UIView()
  override var view: _ApxView? { ui }
  override var elements: [_ApxNode] { [self] }
}
final class _ApxCanvasNode: _ApxLeaf<_ApxCanvasView> {
  var renderer: (inout GraphicsContext, CGSize) -> Void = { _, _ in }
  let symbols: _ApxUnseen
  init(_ cx: _ApxContext) {
    symbols = _ApxUnseen(cx)
    super.init(_ApxCanvasView(), cx)
    children = [symbols]
    cx.host.viewsChanged(symbols)
    ui.paint = { [weak self] c, size in
      guard let self else { return }
      var g = GraphicsContext(c, _ApxCanvasWorld(environment: context.environment, traits: ui.traitCollection, symbols: symbols), CGRect(origin: .zero, size: size))
      _apxTracking(self) { self.renderer(&g, size) }
    }
  }
  /// The renderer has read an object that is another now.
  override func update() { ui.setNeedsDisplay() }
  override var drawn: [_ApxNode] { [] }
  override func measure(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() }
  override func arrange(_ r: CGRect) {
    super.arrange(r)
    symbols.children.first?.place(CGRect(x: 0, y: 0, width: 1, height: 1), .unspecified)
    ui.setNeedsDisplay()
  }
}
final class _ApxCanvasView: UIView {
  var paint: ((CGContext, CGSize) -> Void)?
  init() { super.init(frame: .zero); isOpaque = false; contentMode = .redraw; layer.masksToBounds = true }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  override func draw(_ r: CGRect) { if let c = UIGraphicsGetCurrentContext() { paint?(c, bounds.size) } }
  override func traitCollectionDidChange(_ p: UITraitCollection?) { super.traitCollectionDidChange(p); setNeedsDisplay() }
}

/// What all copies of a context share: where they draw and what they find there.
final class _ApxCanvasWorld {
  let environment: EnvironmentValues, traits: UITraitCollection
  let symbols: _ApxUnseen?
  init(environment e: EnvironmentValues, traits t: UITraitCollection, symbols s: _ApxUnseen?) { environment = e; traits = t; symbols = s }
}
/// The state of one copy.
@usableFromInline final class _ApxGraphics {
  let target: CGContext, world: _ApxCanvasWorld, bounds: CGRect
  var transform = CGAffineTransform.identity, opacity = 1.0, blendMode = GraphicsContext.BlendMode.normal
  /// In the coordinates of the canvas.
  var clips: [(path: CGPath?, eo: Bool, mask: CGImage?)] = [], filters: [GraphicsContext.Filter] = [], environment: EnvironmentValues
  /// Of a layer: what it is drawn into.
  var below: _ApxGraphics?
  init(_ c: CGContext, _ w: _ApxCanvasWorld, _ b: CGRect) { target = c; world = w; bounds = b; environment = w.environment }
  init(_ o: _ApxGraphics) {
    target = o.target; world = o.world; bounds = o.bounds; transform = o.transform; opacity = o.opacity; blendMode = o.blendMode
    clips = o.clips; filters = o.filters; environment = o.environment; below = o.below
  }
}

@frozen public struct GraphicsContext {                                          // LAYOUT: probed
  @usableFromInline var _apx: _ApxGraphics
  init(_ c: CGContext, _ w: _ApxCanvasWorld, _ b: CGRect) { _apx = _ApxGraphics(c, w, b) }
  private mutating func own() -> _ApxGraphics { if !isKnownUniquelyReferenced(&_apx) { _apx = _ApxGraphics(_apx) }; return _apx }

  @frozen public struct BlurOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let opaque = BlurOptions(rawValue: 1)
    public static let dithersResult = BlurOptions(rawValue: 2)
  }
  @frozen public struct FilterOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let linearColor = FilterOptions(rawValue: 1)
  }
  @frozen public struct ShadowOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let shadowAbove = ShadowOptions(rawValue: 1)
    public static let shadowOnly = ShadowOptions(rawValue: 2)
    public static let invertsAlpha = ShadowOptions(rawValue: 4)
    public static let disablesGroup = ShadowOptions(rawValue: 8)
  }
  @frozen public struct GradientOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let `repeat` = GradientOptions(rawValue: 1)
    public static let mirror = GradientOptions(rawValue: 2)
    public static let linearColor = GradientOptions(rawValue: 4)
  }
  @frozen public struct ClipOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let inverse = ClipOptions(rawValue: 1)
  }
  @frozen public struct BlendMode: RawRepresentable, Equatable, Sendable {
    public let rawValue: Int32
    @inlinable public init(rawValue: Int32) { self.rawValue = rawValue }
    private init(_ m: CGBlendMode) { rawValue = m.rawValue }
    public static var normal: BlendMode { BlendMode(.normal) }
    public static var multiply: BlendMode { BlendMode(.multiply) }
    public static var screen: BlendMode { BlendMode(.screen) }
    public static var overlay: BlendMode { BlendMode(.overlay) }
    public static var darken: BlendMode { BlendMode(.darken) }
    public static var lighten: BlendMode { BlendMode(.lighten) }
    public static var colorDodge: BlendMode { BlendMode(.colorDodge) }
    public static var colorBurn: BlendMode { BlendMode(.colorBurn) }
    public static var softLight: BlendMode { BlendMode(.softLight) }
    public static var hardLight: BlendMode { BlendMode(.hardLight) }
    public static var difference: BlendMode { BlendMode(.difference) }
    public static var exclusion: BlendMode { BlendMode(.exclusion) }
    public static var hue: BlendMode { BlendMode(.hue) }
    public static var saturation: BlendMode { BlendMode(.saturation) }
    public static var color: BlendMode { BlendMode(.color) }
    public static var luminosity: BlendMode { BlendMode(.luminosity) }
    public static var clear: BlendMode { BlendMode(.clear) }
    public static var copy: BlendMode { BlendMode(.copy) }
    public static var sourceIn: BlendMode { BlendMode(.sourceIn) }
    public static var sourceOut: BlendMode { BlendMode(.sourceOut) }
    public static var sourceAtop: BlendMode { BlendMode(.sourceAtop) }
    public static var destinationOver: BlendMode { BlendMode(.destinationOver) }
    public static var destinationIn: BlendMode { BlendMode(.destinationIn) }
    public static var destinationOut: BlendMode { BlendMode(.destinationOut) }
    public static var destinationAtop: BlendMode { BlendMode(.destinationAtop) }
    public static var xor: BlendMode { BlendMode(.xor) }
    public static var plusDarker: BlendMode { BlendMode(.plusDarker) }
    public static var plusLighter: BlendMode { BlendMode(.plusLighter) }
  }

  public struct Filter {
    enum Kind {
      case project(ProjectionTransform), shadow(Color, CGFloat, CGFloat, CGFloat, BlendMode, ShadowOptions), blur(CGFloat, Bool), matrix((EnvironmentValues) -> _ApxColorMatrix)
      case threshold(Double, Double, Color), alphaMultiply(Color)
    }
    var kind: Kind
    public static func projectionTransform(_ matrix: ProjectionTransform) -> Filter { Filter(kind: .project(matrix)) }
    public static func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0, blendMode: BlendMode = .normal, options: ShadowOptions = ShadowOptions()) -> Filter { Filter(kind: .shadow(color, radius, x, y, blendMode, options)) }
    public static func colorMultiply(_ color: Color) -> Filter { Filter(kind: .matrix { _ApxColorEffect(kind: .multiply(color)).matrix($0) }) }
    public static func colorMatrix(_ matrix: ColorMatrix) -> Filter { Filter(kind: .matrix { _ in matrix.own }) }
    public static func hueRotation(_ angle: Angle) -> Filter { Filter(kind: .matrix { _ in .hue(angle.radians) }) }
    public static func saturation(_ amount: Double) -> Filter { Filter(kind: .matrix { _ in .saturation(amount) }) }
    public static func brightness(_ amount: Double) -> Filter { Filter(kind: .matrix { _ in .brightness(amount) }) }
    public static func contrast(_ amount: Double) -> Filter { Filter(kind: .matrix { _ in .contrast(amount) }) }
    public static func colorInvert(_ amount: Double = 1) -> Filter {
      Filter(kind: .matrix { _ in let k = 1 - 2 * amount; return _ApxColorMatrix(m: [k, 0, 0, 0, amount, 0, k, 0, 0, amount, 0, 0, k, 0, amount, 0, 0, 0, 1, 0]) })
    }
    public static func grayscale(_ amount: Double) -> Filter { saturation(1 - amount) }
    public static var luminanceToAlpha: Filter { Filter(kind: .matrix { _ in .luminance }) }
    public static func blur(radius: CGFloat, options: BlurOptions = BlurOptions()) -> Filter { Filter(kind: .blur(radius, options.contains(.opaque))) }
    public static func alphaThreshold(min: Double, max: Double = 1, color: Color = Color.black) -> Filter { Filter(kind: .threshold(min, max, color)) }
    public static func alphaMultiply(_ color: Color) -> Filter { Filter(kind: .alphaMultiply(color)) }
  }

  public struct Shading {
    /// With the places of the canvas in the fill, not parts of what is filled.
    var isAbsolute = false, isBackdrop = false, fill: (EnvironmentValues) -> _ApxFill
    public static var backdrop: Shading { Shading(isBackdrop: true) { _ in .color(red: 0, green: 0, blue: 0, alpha: 0) } }
    public static var foreground: Shading { style(ForegroundStyle()) }
    public static func palette(_ array: [Shading]) -> Shading { array.first ?? foreground }
    public static func color(_ color: Color) -> Shading { style(color) }
    public static func color(_ colorSpace: Color.RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) -> Shading { color(Color(colorSpace, red: red, green: green, blue: blue, opacity: opacity)) }
    public static func color(_ colorSpace: Color.RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) -> Shading { color(Color(colorSpace, white: white, opacity: opacity)) }
    public static func style<S: ShapeStyle>(_ style: S) -> Shading { Shading { S._apxFill(style, $0, level: 0) } }
    public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint, options: GradientOptions = GradientOptions()) -> Shading {
      let more: CGFloat = options.isDisjoint(with: [.repeat, .mirror]) ? 0 : 32, d = CGPoint(x: endPoint.x - startPoint.x, y: endPoint.y - startPoint.y)
      return Shading(isAbsolute: true) {
        again(gradient, options, before: Int(more), after: Int(more)).fill($0, .linear(from: UnitPoint(x: startPoint.x - d.x * more, y: startPoint.y - d.y * more), to: UnitPoint(x: endPoint.x + d.x * more, y: endPoint.y + d.y * more)), 0)
      }
    }
    public static func radialGradient(_ gradient: Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat, options: GradientOptions = GradientOptions()) -> Shading {
      let more: CGFloat = options.isDisjoint(with: [.repeat, .mirror]) ? 0 : 32
      return Shading(isAbsolute: true) { again(gradient, options, before: 0, after: Int(more)).fill($0, .radial(center: UnitPoint(x: center.x, y: center.y), from: startRadius, to: endRadius + (endRadius - startRadius) * more), 0) }
    }
    public static func conicGradient(_ gradient: Gradient, center: CGPoint, angle: Angle = Angle(), options: GradientOptions = GradientOptions()) -> Shading {
      Shading(isAbsolute: true) { gradient.fill($0, .angular(center: UnitPoint(x: center.x, y: center.y), from: angle.radians, to: angle.radians + 2 * .pi), 0) }
    }
    public static func tiledImage(_ image: Image, origin: CGPoint = .zero, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) -> Shading {
      Shading(isAbsolute: true) {
        let f = ImagePaint._apxFill(ImagePaint(image: image, sourceRect: sourceRect, scale: scale), $0, level: 0)
        guard case .image(var i) = f else { return f }
        i.origin = origin
        return .image(i)
      }
    }
    /// The stops again and again, so far that the ends are out of sight.
    private static func again(_ g: Gradient, _ o: GradientOptions, before: Int, after: Int) -> Gradient {
      if before + after == 0 { return g }
      let n = CGFloat(before + after + 1)
      return Gradient(stops: (-before ... after).flatMap { i -> [Gradient.Stop] in
        let s = o.contains(.mirror) && i % 2 != 0 ? g.stops.reversed().map { Gradient.Stop(color: $0.color, location: 1 - $0.location) } : g.stops
        return s.map { Gradient.Stop(color: $0.color, location: (CGFloat(i + before) + $0.location) / n) }
      })
    }
  }

  public struct ResolvedImage {
    public let size: CGSize, baseline: CGFloat
    public var shading: Shading?
    let image: UIImage, isTemplate: Bool
  }
  public struct ResolvedText {
    public var shading: Shading
    var text: NSAttributedString, hasOwnColor: Bool
    var shown: NSAttributedString { text }
    public func measure(in size: CGSize) -> CGSize {
      let most: CGFloat = 1e5, r = text.boundingRect(with: CGSize(width: min(size.width, most), height: min(size.height, most)), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
      return CGSize(width: ceil(r.width), height: ceil(r.height))
    }
    private var font: UIFont { text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont ?? .systemFont(ofSize: 17) : .systemFont(ofSize: 17) }
    public func firstBaseline(in size: CGSize) -> CGFloat { font.ascender }
    public func lastBaseline(in size: CGSize) -> CGFloat { measure(in: size).height + font.descender }
  }
  public struct ResolvedSymbol { public let size: CGSize; let layer: CALayer }

  // MARK: State

  public var opacity: Double { get { _apx.opacity } set { own().opacity = newValue } }
  public var blendMode: BlendMode { get { _apx.blendMode } set { own().blendMode = newValue } }
  public var environment: EnvironmentValues { _apx.environment }
  public var transform: CGAffineTransform { get { _apx.transform } set { own().transform = newValue } }
  public mutating func scaleBy(x: CGFloat, y: CGFloat) { own().transform = _apx.transform.scaledBy(x: x, y: y) }
  public mutating func translateBy(x: CGFloat, y: CGFloat) { own().transform = _apx.transform.translatedBy(x: x, y: y) }
  public mutating func rotate(by angle: Angle) { own().transform = _apx.transform.rotated(by: CGFloat(angle.radians)) }
  public mutating func concatenate(_ matrix: CGAffineTransform) { own().transform = matrix.concatenating(_apx.transform) }
  public var clipBoundingRect: CGRect {
    var r = _apx.bounds
    for c in _apx.clips { if let p = c.path { r = r.intersection(p.boundingBox) } }
    return r.applying(_apx.transform.inverted())
  }
  public mutating func clip(to path: Path, style: FillStyle = FillStyle(), options: ClipOptions = ClipOptions()) {
    var t = _apx.transform
    let p = path.cg.copy(using: &t) ?? path.cg
    if options.contains(.inverse) {
      let all = CGMutablePath()
      all.addRect(_apx.bounds.insetBy(dx: -1e4, dy: -1e4)); all.addPath(p)
      own().clips.append((all, true, nil))
    } else { own().clips.append((p, style.isEOFilled, nil)) }
  }
  public mutating func clipToLayer(opacity: Double = 1, options: ClipOptions = ClipOptions(), content: (inout GraphicsContext) throws -> Void) rethrows {
    let image = try _apx.picture { g in
      if options.contains(.inverse) { g.fill(Path(_apx.bounds), with: .color(.black)); g.blendMode = .destinationOut }
      g.transform = _apx.transform; g.opacity = opacity
      try content(&g)
    }
    own().clips.append((nil, false, image))
  }
  public mutating func addFilter(_ filter: Filter, options: FilterOptions = FilterOptions()) { own().filters.append(filter) }

  // MARK: Drawing

  public func resolve(_ shading: Shading) -> Shading { let f = shading.fill(_apx.environment); return Shading(isAbsolute: shading.isAbsolute, isBackdrop: shading.isBackdrop) { _ in f } }
  public func resolve(_ image: Image) -> ResolvedImage {
    let i = image.picture(_apx.environment) ?? UIImage()
    let isTemplate = i.renderingMode == .alwaysTemplate || (i.isSymbolImage && i.renderingMode != .alwaysOriginal)
    return ResolvedImage(size: i.size, baseline: i.size.height - (i.baselineOffsetFromBottom ?? 0), shading: isTemplate ? .foreground : nil, image: i, isTemplate: isTemplate)
  }
  public func resolve(_ text: Text) -> ResolvedText {
    let s = NSMutableAttributedString()
    for r in text.shown(_apx.environment) { s.append(r.attributed(_apx.environment)) }
    return ResolvedText(shading: .foreground, text: s, hasOwnColor: true)
  }
  public func resolveSymbol<ID: Hashable>(id: ID) -> ResolvedSymbol? {
    guard let all = _apx.world.symbols else { return nil }
    for e in all.children.flatMap({ $0.children.flatMap(\.elements) }) {
      guard case .tagged(let t)? = e.trait(TagValueTraitKey<ID>.self), t == id else { continue }
      var views: [_ApxView] = []
      e.collect(&views)
      let size = e.frame?.size ?? e.size(.unspecified), box = UIView(frame: CGRect(origin: .zero, size: size))
      // The views stay where they are: their picture is drawn.
      let r = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.opaque = false; return f }())
      box.layer.contents = r.image { c in
        for v in views { v.layoutIfNeeded(); c.cgContext.saveGState(); c.cgContext.translateBy(x: v.frame.minX, y: v.frame.minY); v.layer.render(in: c.cgContext); c.cgContext.restoreGState() }
      }.cgImage
      return ResolvedSymbol(size: size, layer: box.layer)
    }
    return nil
  }
  public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
    let image = try _apx.picture { g in g.transform = _apx.transform; g.own().environment = _apx.environment; g.own().below = _apx; try content(&g) }
    _apx.draw(plain: true) { c in _apx.put(image, in: _apx.bounds, c) }
  }
  public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) { paint(path, shading, nil, style) }
  public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) { paint(path, shading, style, FillStyle()) }
  public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) { stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth)) }
  private func paint(_ p: Path, _ s: Shading, _ line: StrokeStyle?, _ how: FillStyle) {
    let f = s.fill(_apx.environment), path = p.cg
    if path.isEmpty { return }
    if s.isBackdrop {
      guard let behind = _apx.behind() else { return }
      _apx.draw { c in
        c.addPath(line.map { p.strokedPath($0).cg } ?? path); c.clip(using: line == nil && how.isEOFilled ? .evenOdd : .winding)
        c.concatenate(_apx.transform.inverted()); _apx.put(behind, in: _apx.bounds, c)
      }
      return
    }
    _apx.draw { c in f.paint(path, line, how, in: c, box: s.isAbsolute ? CGRect(x: 0, y: 0, width: 1, height: 1) : path.boundingBoxOfPath, _apx.world.traits) }
  }

  public func draw(_ image: ResolvedImage, in rect: CGRect, style: FillStyle = FillStyle()) {
    _apx.draw { c in
      UIGraphicsPushContext(c)
      if image.isTemplate, let f = image.shading?.fill(_apx.environment) {
        if let k = f.solid { image.image.withTintColor(k.resolvedColor(with: _apx.world.traits), renderingMode: .alwaysOriginal).draw(in: rect) } else {
          c.beginTransparencyLayer(auxiliaryInfo: nil)
          image.image.draw(in: rect); c.setBlendMode(.sourceIn)
          f.paint(CGPath(rect: rect, transform: nil), nil, FillStyle(), in: c, box: image.shading!.isAbsolute ? CGRect(x: 0, y: 0, width: 1, height: 1) : rect, _apx.world.traits)
          c.endTransparencyLayer()
        }
      } else { image.image.draw(in: rect) }
      UIGraphicsPopContext()
    }
  }
  public func draw(_ image: ResolvedImage, at point: CGPoint, anchor: UnitPoint = .center) { draw(image, in: box(image.size, point, anchor)) }
  public func draw(_ image: Image, in rect: CGRect, style: FillStyle = FillStyle()) { draw(resolve(image), in: rect, style: style) }
  public func draw(_ image: Image, at point: CGPoint, anchor: UnitPoint = .center) { draw(resolve(image), at: point, anchor: anchor) }
  public func draw(_ text: ResolvedText, in rect: CGRect) {
    _apx.draw { c in
      UIGraphicsPushContext(c)
      _apx.world.traits.performAsCurrent { text.shown.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil) }
      UIGraphicsPopContext()
    }
  }
  public func draw(_ text: ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) { draw(text, in: box(text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity)), point, anchor)) }
  public func draw(_ text: Text, in rect: CGRect) { draw(resolve(text), in: rect) }
  public func draw(_ text: Text, at point: CGPoint, anchor: UnitPoint = .center) { draw(resolve(text), at: point, anchor: anchor) }
  public func draw(_ symbol: ResolvedSymbol, in rect: CGRect) {
    guard let i = symbol.layer.contents else { return }
    _apx.draw { c in _apx.put(i as! CGImage, in: rect, c) }
  }
  public func draw(_ symbol: ResolvedSymbol, at point: CGPoint, anchor: UnitPoint = .center) { draw(symbol, in: box(symbol.size, point, anchor)) }
  private func box(_ z: CGSize, _ p: CGPoint, _ a: UnitPoint) -> CGRect { CGRect(x: p.x - a.x * z.width, y: p.y - a.y * z.height, width: z.width, height: z.height) }
  public func withCGContext(content: (CGContext) throws -> Void) rethrows {
    var problem: Error?
    func go() throws { try _apx.draw { c in do { try content(c) } catch { problem = error } }; if let problem { throw problem } }
    try go()
  }
}
@_silgen_name("ApxCGContextCreatePicture") private func contextPicture(_ c: CGContext) -> Unmanaged<CGImage>?
extension _ApxGraphics {
  /// What is there already. UNDOCUMENTED: in a layer, what is under that, and over it what the layer has so far.
  func behind() -> CGImage? {
    let under = below?.behind(), m = target.ctm
    guard let own = contextPicture(target)?.takeRetainedValue(), m.a * m.d - m.b * m.c != 0 else { return under }
    return picture { g in
      let c = g._apx.target
      if let under { put(under, in: bounds, c) }
      c.concatenate(m.inverted()); c.draw(own, in: CGRect(x: 0, y: 0, width: own.width, height: own.height))
    }
  }
  /// All of the canvas as `content` draws it, in its own resolution; or another part of the plane.
  func picture(_ part: CGRect? = nil, _ content: (inout GraphicsContext) throws -> Void) rethrows -> CGImage {
    let bounds = part ?? self.bounds, m = target.ctm, scale = max(1, sqrt(abs(m.a * m.d - m.b * m.c))), w = max(1, Int(ceil(bounds.width * scale))), h = max(1, Int(ceil(bounds.height * scale)))
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale); c.translateBy(x: -bounds.minX, y: -bounds.minY)
    var g = GraphicsContext(c, world, bounds)
    try content(&g)
    return c.makeImage()!
  }
  /// An image of Core Graphics', whose y goes up.
  func put(_ i: CGImage, in r: CGRect, _ c: CGContext) { c.saveGState(); c.translateBy(x: 0, y: r.minY + r.maxY); c.scaleBy(x: 1, y: -1); c.draw(i, in: r); c.restoreGState() }

  /// Runs `f` in the context as this copy has it. `plain`: `f` draws in the coordinates of the canvas.
  func draw(plain: Bool = false, _ f: (CGContext) -> Void) {
    let c = target
    c.saveGState()
    for k in clips {
      if let p = k.path { c.addPath(p); c.clip(using: k.eo ? .evenOdd : .winding) }
      if let m = k.mask { c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1); c.clip(to: bounds, mask: m); c.scaleBy(x: 1, y: -1); c.translateBy(x: 0, y: -bounds.height) }
    }
    c.setBlendMode(CGBlendMode(rawValue: blendMode.rawValue)!)
    c.setAlpha(CGFloat(max(0, min(1, opacity))))
    if filters.isEmpty {
      if !plain { c.concatenate(transform) }
      f(c)
    } else {
      // What is drawn, then each filter's picture of it.
      var i = picture { g in g._apx.target.concatenate(plain ? .identity : transform); f(g._apx.target) }
      for x in filters.dropLast() { i = filtered(i, x) }
      if case .shadow(let color, let r, let x, let y, let mode, let o) = filters.last!.kind, o.contains(.disablesGroup) {
        // Each by itself into what is there.
        let shade = shadow(of: i, color, r, x, y, o)
        func cast() { c.saveGState(); if mode != .normal { c.setBlendMode(CGBlendMode(rawValue: mode.rawValue)!) }; put(shade, in: bounds, c); c.restoreGState() }
        if !o.contains(.shadowAbove) { cast() }
        if !o.contains(.shadowOnly) { put(i, in: bounds, c) }
        if o.contains(.shadowAbove) { cast() }
      } else { put(filtered(i, filters.last!), in: bounds, c) }
    }
    c.restoreGState()
  }
  /// Each source alpha selects one premultiplied RGBA pixel. Work at the image's
  /// resolution so a filter following a blur sees the intermediate alpha values.
  private func tinted(_ image: CGImage, _ color: Color, coverage: (Double) -> Double) -> CGImage {
    let rgba = color.box.kind.fill(environment).uiColor.resolvedColor(with: world.traits).rgba
    func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
    var table = [UInt32]()
    for i in 0...255 {
      let alpha = coverage(Double(i) / 255) * unit(rgba[3]) * 255
      func channel(_ index: Int) -> UInt32 { UInt32((unit(rgba[index]) * alpha).rounded()) }
      let pixel = channel(0) | (channel(1) << 8) | (channel(2) << 16) | (UInt32(alpha.rounded()) << 24)
      table.append(pixel.littleEndian)
    }
    let w = image.width, h = image.height
    var pixels = [UInt32](repeating: 0, count: w * h)
    return pixels.withUnsafeMutableBufferPointer { buffer in
      let c = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      for p in buffer.indices { buffer[p] = table[Int(UInt32(littleEndian: buffer[p]) >> 24)] }
      return c.makeImage()!
    }
  }
  /// The alpha of a picture in a color, blurred and moved. With `invertsAlpha` it is cast by all around the picture, which goes on out of the canvas.
  private func shadow(of i: CGImage, _ color: Color, _ r: CGFloat, _ x: CGFloat, _ y: CGFloat, _ o: GraphicsContext.ShadowOptions) -> CGImage {
    let isInverted = o.contains(.invertsAlpha), more = 3 * max(0, r) + 1
    // Moved first: what an offset takes far away needs no room.
    let box = bounds.insetBy(dx: -more, dy: -more)
    let wide = picture(box) { g in put(i, in: bounds.offsetBy(dx: x, dy: y), g._apx.target) }
    let l = CALayer(), all = CALayer()
    all.frame = bounds; l.frame = box; l.contents = tinted(wide, color) { isInverted ? 1 - $0 : $0 }
    if r > 0 { l.filters = [_apxBlur(Double(r), false)] }
    all.addSublayer(l)
    // Blurred in all of the box, whose edge would be seen else.
    let cast = picture(box) { g in all.render(in: g._apx.target) }
    return picture { g in put(cast, in: box, g._apx.target) }
  }
  /// By way of a layer, whose filters the renderer knows, or the source alpha alone.
  private func filtered(_ i: CGImage, _ f: GraphicsContext.Filter) -> CGImage {
    let l = CALayer(), all = CALayer()
    all.frame = bounds; l.frame = bounds; l.contents = i; all.addSublayer(l)
    switch f.kind {
    case .blur(let r, let isOpaque): if r > 0 { l.filters = [_apxBlur(Double(r), isOpaque)] }
    case .matrix(let m): l.filters = [m(environment).filter]
    case .project(let t):
      l.anchorPoint = .zero; l.position = .zero
      l.transform = CATransform3D(m11: t.m11, m12: t.m12, m13: 0, m14: t.m13, m21: t.m21, m22: t.m22, m23: 0, m24: t.m23, m31: 0, m32: 0, m33: 1, m34: 0, m41: t.m31, m42: t.m32, m43: 0, m44: t.m33)
    case .shadow(let color, let r, let x, let y, let mode, let o):
      let shade = shadow(of: i, color, r, x, y, o), above = o.contains(.shadowAbove)
      // Under what casts it a mode has nothing to work on but that, as both are drawn by themselves first.
      return picture { g in
        let c = g._apx.target
        if above && !o.contains(.shadowOnly) { put(i, in: bounds, c) }
        c.saveGState(); c.setBlendMode(CGBlendMode(rawValue: mode.rawValue)!); put(shade, in: bounds, c); c.restoreGState()
        if !above && !o.contains(.shadowOnly) { put(i, in: bounds, c) }
      }
    case .threshold(let low, let high, let color): return tinted(i, color) { $0 >= low && $0 <= high ? 1 : 0 }
    case .alphaMultiply(let color): return tinted(i, color) { $0 }
    }
    return picture { g in all.render(in: g._apx.target) }
  }
}

@frozen public struct ColorMatrix: Equatable, Sendable {
  public var r1: Float = 1, r2: Float = 0, r3: Float = 0, r4: Float = 0, r5: Float = 0
  public var g1: Float = 0, g2: Float = 1, g3: Float = 0, g4: Float = 0, g5: Float = 0
  public var b1: Float = 0, b2: Float = 0, b3: Float = 1, b4: Float = 0, b5: Float = 0
  public var a1: Float = 0, a2: Float = 0, a3: Float = 0, a4: Float = 1, a5: Float = 0
  @inlinable public init() {}
  var own: _ApxColorMatrix { _ApxColorMatrix(m: [r1, r2, r3, r4, r5, g1, g2, g3, g4, g5, b1, b2, b3, b4, b5, a1, a2, a3, a4, a5].map(Double.init)) }
}

extension Image {
  /// An image that is drawn when it is shown, in the resolution and the colors of its place.
  public init(size: CGSize, label: Text? = nil, opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, renderer: @escaping (inout GraphicsContext) -> Void) {
    self.init(.drawn(_ApxDrawing(label) { e in
      let f = UIGraphicsImageRendererFormat()
      f.opaque = opaque
      return UIGraphicsImageRenderer(size: size, format: f).image { c in
        var g = GraphicsContext(c.cgContext, _ApxCanvasWorld(environment: e, traits: e.traits, symbols: nil), CGRect(origin: .zero, size: size))
        renderer(&g)
      }
    }))
  }
}
final class _ApxDrawing: NSObject {
  let label: Text?, make: (EnvironmentValues) -> UIImage
  init(_ l: Text?, _ m: @escaping (EnvironmentValues) -> UIImage) { label = l; make = m }
}

/// A picture of views, made whenever one is asked for. Who read one of its values hears of a change, with Observation as with Combine.
public final class ImageRenderer<Content: View>: ObservableObject, Observable {
  private struct Said { var content: Content, proposedSize = ProposedViewSize.unspecified, scale: CGFloat = 1, isOpaque = false, colorMode = ColorRenderingMode.nonLinear }
  private var said: Said
  private let seen = ObservationRegistrar()
  private subscript<T>(_ own: ReferenceWritableKeyPath<ImageRenderer, T>, _ p: WritableKeyPath<Said, T>) -> T {
    get { seen.access(self, keyPath: own); return said[keyPath: p] }
    set { objectWillChange.send(); seen.withMutation(of: self, keyPath: own) { said[keyPath: p] = newValue } }
  }
  public var content: Content { get { self[\.content, \.content] } set { self[\.content, \.content] = newValue } }
  public var proposedSize: ProposedViewSize { get { self[\.proposedSize, \.proposedSize] } set { self[\.proposedSize, \.proposedSize] = newValue } }
  public var scale: CGFloat { get { self[\.scale, \.scale] } set { self[\.scale, \.scale] = newValue } }
  public var isOpaque: Bool { get { self[\.isOpaque, \.isOpaque] } set { self[\.isOpaque, \.isOpaque] = newValue } }
  public var colorMode: ColorRenderingMode { get { self[\.colorMode, \.colorMode] } set { self[\.colorMode, \.colorMode] = newValue } }
  public let objectWillChange = PassthroughSubject<Void, Never>()
  public init(content: Content) { said = Said(content: content) }
  public func render(rasterizationScale: CGFloat = 1, renderer: (CGSize, (CGContext) -> Void) -> Void) {
    let box = UIView()
    let host = _ApxHost(box, _ApxUIKit.shared, bounds: { [unowned box] in box.bounds })
    host.set(content, EnvironmentValues())
    let size = host.sizeThatFits(proposedSize)
    box.frame = CGRect(origin: .zero, size: size)
    host.boundsChanged(); host.flush(); box.layoutIfNeeded()
    renderer(size) { c in
      // As documented, the context has the origin of Core Graphics.
      c.saveGState(); c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
      box.layer.render(in: c); c.restoreGState()
    }
    host.end()
  }
  public var cgImage: CGImage? {
    var out: CGImage?
    render { size, draw in
      let w = Int(ceil(size.width * scale)), h = Int(ceil(size.height * scale))
      guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
      if isOpaque { c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
      c.scaleBy(x: scale, y: scale)
      draw(c); out = c.makeImage()
    }
    return out
  }
  public var uiImage: UIImage? { cgImage.map { UIImage(cgImage: $0, scale: scale, orientation: .up) } }
}
#endif

// A shape on the screen: its outline in a layer of its own, or painted where its style is more than one color.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

@frozen public struct _ShapeView<Content: Shape, Style: ShapeStyle>: View {      // LAYOUT: probed
  public typealias Body = Never
  public var shape: Content
  public var style: Style
  public var fillStyle: FillStyle
  @inlinable public init(shape: Content, style: Style, fillStyle: FillStyle = FillStyle()) { self.shape = shape; self.style = style; self.fillStyle = fillStyle }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxShapeNode<Content, Style> ?? _ApxShapeNode(cx)
    n.take(v.shape, v.style, v.fillStyle, cx, first: n !== old); return n
  }
}
public protocol ShapeView<Content>: View { associatedtype Content: Shape; var shape: Content { get } }
extension _ShapeView: ShapeView {}

/// A shape's line that is drawn as such, not as the area that it covers.
protocol _ApxStrokedKind { func line(in r: CGRect, at n: _ApxNode?) -> (Path, StrokeStyle) }
extension _StrokedShape: _ApxStrokedKind { func line(in r: CGRect, at n: _ApxNode?) -> (Path, StrokeStyle) { (shape.outline(in: r, at: n), style) } }
extension Shape {
  /// `drawn` for the node that shows it, whose `update` runs when an object that the path read has changed.
  func watched(in r: CGRect, at n: _ApxNode) -> (path: Path, line: StrokeStyle?) {
    switch self { case is Rectangle, is RoundedRectangle, is Circle, is Capsule, is Ellipse: return drawn(in: r, at: n); default: return _apxTracking(n) { drawn(in: r, at: n) } }
  }
  func outline(in r: CGRect, at n: _ApxNode?) -> Path { if let n, let p = self as? _ApxPlacedShape { return p.path(in: r, at: n) }; return path(in: r) }
  /// With what the direction of the text does to it.
  func drawn(in r: CGRect, at n: _ApxNode) -> (path: Path, line: StrokeStyle?) {
    let (p, line): (Path, StrokeStyle?) = (self as? _ApxStrokedKind).map { let l = $0.line(in: r, at: n); return (l.0, l.1) } ?? (outline(in: r, at: n), nil)
    guard case .mirrors(let d) = layoutDirectionBehavior, d == n.context.environment.layoutDirection else { return (p, line) }
    return (p.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: r.minX + r.maxX, ty: 0)), line)
  }
}

final class _ApxShapeNode<S: Shape, F: ShapeStyle>: _ApxLeaf<_ApxShapeUIView> {
  private var shape: S?, shown: S?, style: F?, how = FillStyle()
  init(_ cx: _ApxContext) { super.init(_ApxShapeUIView(), cx) }
  func take(_ s: S, _ f: F, _ h: FillStyle, _ cx: _ApxContext, first: Bool) {
    let sameShape = shape.map { _apxSame($0, s) } ?? false, sameFill = how == h
    if sameShape, context.same(cx), sameFill, let style, _apxSame(style, f) { return }
    let was = shown, turned = context.environment.layoutDirection != cx.environment.layoutDirection
    context = cx; shape = s; how = h; style = f
    let fill = F._apxFill(f, cx.environment, level: 0)
    if fill.solid != nil { fade(1, to: fill, traits: cx.environment.traits) { [unowned self] c in ui.behind = fill.behind; ui.fill = .native(c); ui.changed() } }
    else { ui.behind = nil; ui.fill = fill; ui.changed() }
    if sameShape && !turned { if !sameFill { redraw() }; return }
    if let was, !first, S.AnimatableData.self != EmptyAnimatableData.self, was.animatableData != s.animatableData {
      animate(0, to: s, from: was) { [unowned self] in shown = $0; redraw() }
    } else { shown = s }
    sizeChanged()
  }
  override func measure(_ p: ProposedViewSize) -> CGSize { shape!.sizeThatFits(p) }
  override func arrange(_ r: CGRect) { super.arrange(r); redraw() }
  /// Its path has read an object that is another now.
  override func update() { redraw() }
  private func redraw() {
    guard let shown, let frame else { return }
    let d = shown.watched(in: CGRect(origin: .zero, size: frame.size), at: self)
    ui.show(d.path.cg, d.line, how)
  }
}

final class _ApxShapeUIView: UIView {
  override static var layerClass: AnyClass { CAShapeLayer.self }
  var fill = _ApxFill.color(red: 0, green: 0, blue: 0, alpha: 0)
  /// Filters of the renderer for what is behind a material.
  var behind: [Any]?
  private var path: CGPath?, line: StrokeStyle?, how = FillStyle(), painting: _ApxPaintView?
  /// What `painting` was told to draw last.
  private var painted: (path: CGPath, line: StrokeStyle?, how: FillStyle, box: CGRect, fill: _ApxFill, traits: UITraitCollection)?
  init() { super.init(frame: .zero) }
  required init?(coder: NSCoder) { fatalError("made in code only") }

  func show(_ p: CGPath, _ l: StrokeStyle?, _ h: FillStyle) {
    let layer = layer as! CAShapeLayer
    // What moves its frame moves the outline along: a layer does not do that by itself.
    if let from = layer.path, UIView.inheritedAnimationDuration > 0, UIView.areAnimationsEnabled, from != p {
      let a = CABasicAnimation(keyPath: "path")
      a.fromValue = from; a.toValue = p; a.duration = UIView.inheritedAnimationDuration; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      layer.add(a, forKey: "path")
    }
    path = p; line = l; how = h; changed()
  }
  /// The outline or the style is another.
  func changed() {
    guard let path else { return }
    let layer = layer as! CAShapeLayer
    guard let color = fill.solid, how.isAntialiased else {
      layer.path = nil
      let view = painting ?? { let v = _ApxPaintView(); insertSubview(v, at: 0); painting = v; return v }()
      var reach = path.isEmpty ? .zero : path.boundingBoxOfPath
      if let line { reach = reach.insetBy(dx: -line.reach, dy: -line.reach) }
      view.frame = reach.insetBy(dx: -1, dy: -1).integral
      let (fill, line, how, box, traits) = (fill, line, how, bounds, traitCollection)
      view.paint = { c, t in fill.paint(path, line, how, in: c, box: box, t) }
      // Whatever else changed around it, a gradient over the whole screen is not drawn again for it.
      if let p = painted, p.box == box, p.how == how, p.line == line, p.path == path, p.fill.looks(like: fill, p.traits, traits) {} else { view.setNeedsDisplay() }
      painted = (path, line, how, box, fill, traits)
      return
    }
    painting?.removeFromSuperview(); painting = nil; painted = nil
    let shown = color.resolvedColor(with: traitCollection).cgColor
    layer.path = path; layer.backgroundFilters = line == nil ? behind : nil
    layer.fillRule = how.isEOFilled ? .evenOdd : .nonZero
    layer.fillColor = line == nil ? shown : nil
    layer.strokeColor = line == nil ? nil : shown
    if let line {
      layer.lineWidth = line.lineWidth; layer.miterLimit = line.miterLimit
      layer.lineCap = line.lineCap == .round ? .round : line.lineCap == .square ? .square : .butt
      layer.lineJoin = line.lineJoin == .round ? .round : line.lineJoin == .bevel ? .bevel : .miter
      layer.lineDashPattern = line.dash.isEmpty ? nil : line.dash.map { NSNumber(value: Double($0)) }; layer.lineDashPhase = line.dashPhase
    }
  }
  override func traitCollectionDidChange(_ p: UITraitCollection?) { super.traitCollectionDidChange(p); changed() }
  override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { changed() } }
  /// UNDOCUMENTED: a line takes touches where it is drawn, as an area does.
  override func point(inside p: CGPoint, with e: UIEvent?) -> Bool {
    guard let path else { return false }
    if let line { return Path(path).strokedPath(line).contains(p) }
    return path.contains(p, using: how.isEOFilled ? .evenOdd : .winding)
  }
}

// MARK: What one place of a tree goes through on its way to another value

/// Numbers that are animated together.
struct _ApxNumbers: VectorArithmetic, Animatable {
  var v: [Double]
  init(_ v: [Double]) { self.v = v }
  static var zero: Self { Self([]) }
  private static func both(_ a: Self, _ b: Self, _ f: (Double, Double) -> Double) -> Self { Self((0 ..< max(a.v.count, b.v.count)).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) }) }
  static func + (a: Self, b: Self) -> Self { both(a, b, +) }
  static func - (a: Self, b: Self) -> Self { both(a, b, -) }
  mutating func scale(by rhs: Double) { for i in v.indices { v[i] *= rhs } }
  var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
}
private final class _ApxShown { var v: [Double], color: UIColor?; init(_ v: [Double]) { self.v = v } }
extension _ApxNode {
  /// To new numbers, from those that are shown now: by the animation of the change that is going on, if it has one. A first value is there at once.
  final func fade(_ key: Int, to new: [Double], _ t: Transaction? = nil, _ apply: @escaping ([Double]) -> Void) {
    let slot = -100 - key
    guard let s = slots[slot] as? _ApxShown else { slots[slot] = _ApxShown(new); apply(new); return }
    if s.v == new { apply(new); return }
    animate(100 + key, to: _ApxNumbers(new), from: _ApxNumbers(s.v), t) { s.v = $0.v; apply($0.v) }
  }
  /// The same for a color. One that follows dark mode is given as it is when it does not move.
  final func fade(_ key: Int, to new: _ApxFill, traits t: UITraitCollection, _ apply: @escaping (UIColor) -> Void) {
    let slot = -100 - key, to = new.uiColor, end = to.resolvedColor(with: t).rgba
    guard let s = slots[slot] as? _ApxShown else { slots[slot] = _ApxShown(end); apply(to); return }
    if s.v == end { apply(to); return }
    animate(100 + key, to: _ApxNumbers(end), from: _ApxNumbers(s.v)) { n in
      s.v = n.v
      apply(n.v == end ? to : UIColor(red: CGFloat(n.v[0]), green: CGFloat(n.v[1]), blue: CGFloat(n.v[2]), alpha: CGFloat(n.v[3])))
    }
  }
}

// MARK: fill, stroke

/// A shape over the ones that it was made after: `Circle().fill(.red).stroke(.black)`. In an app as Xcode builds it an alignment follows the
/// background, as in what `background(_:)` gives.
@usableFromInline typealias _ApxLayered<S: Shape, Style: ShapeStyle, Background: View> = ModifiedContent<_ShapeView<S, Style>, _BackgroundModifier<Background>>
private func _apxLayered<S: Shape, F: ShapeStyle, B: View>(_ v: _ApxLayered<S, F, B>, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
  B.self == EmptyView.self ? _ShapeView<S, F>._apxNode(v.content, old, cx) : _ApxLayered<S, F, B>._apxNode(v, old, cx)
}
@frozen public struct FillShapeView<Content: Shape, Style: ShapeStyle, Background: View>: ShapeView {  // LAYOUT: guess
  public typealias Body = Never
  @usableFromInline var _view: _ApxLayered<Content, Style, Background>
  public var shape: Content { get { _view.content.shape } set { _view.content.shape = newValue } }
  public var style: Style { get { _view.content.style } set { _view.content.style = newValue } }
  public var fillStyle: FillStyle { get { _view.content.fillStyle } set { _view.content.fillStyle = newValue } }
  public var background: Background { get { _view.modifier.background } set { _view.modifier.background = newValue } }
  public init(shape: Content, style: Style, fillStyle: FillStyle, background: Background) {
    _view = _ApxLayered(content: _ShapeView(shape: shape, style: style, fillStyle: fillStyle), modifier: _BackgroundModifier(background: background))
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxLayered(v._view, old, cx) }
}
@frozen public struct StrokeShapeView<Content: Shape, Style: ShapeStyle, Background: View>: ShapeView {  // LAYOUT: probed (Layouts as Xcode builds it)
  public typealias Body = Never
  @usableFromInline var _view: _ApxLayered<_StrokedShape<Content>, Style, Background>
  public var shape: Content { get { _view.content.shape.shape } set { _view.content.shape.shape = newValue } }
  public var style: Style { get { _view.content.style } set { _view.content.style = newValue } }
  public var strokeStyle: StrokeStyle { get { _view.content.shape.style } set { _view.content.shape.style = newValue } }
  public var isAntialiased: Bool { get { _view.content.fillStyle.isAntialiased } set { _view.content.fillStyle.isAntialiased = newValue } }
  public var background: Background { get { _view.modifier.background } set { _view.modifier.background = newValue } }
  public init(shape: Content, style: Style, strokeStyle: StrokeStyle, isAntialiased: Bool, background: Background) {
    _view = _ApxLayered(content: _ShapeView(shape: _StrokedShape(shape: shape, style: strokeStyle), style: style, fillStyle: FillStyle(antialiased: isAntialiased)), modifier: _BackgroundModifier(background: background))
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxLayered(v._view, old, cx) }
}
@frozen public struct StrokeBorderShapeView<Content: InsettableShape, Style: ShapeStyle, Background: View>: ShapeView {  // LAYOUT: probed (Classic as Xcode builds it)
  public typealias Body = Never
  public var shape: Content
  @usableFromInline var _view: _ApxLayered<_StrokedShape<Content.InsetShape>, Style, Background>
  public var style: Style { get { _view.content.style } set { _view.content.style = newValue } }
  public var strokeStyle: StrokeStyle { get { _view.content.shape.style } set { _view.content.shape = _StrokedShape(shape: shape.inset(by: newValue.lineWidth / 2), style: newValue) } }
  public var isAntialiased: Bool { get { _view.content.fillStyle.isAntialiased } set { _view.content.fillStyle.isAntialiased = newValue } }
  public var background: Background { get { _view.modifier.background } set { _view.modifier.background = newValue } }
  public init(shape: Content, style: Style, strokeStyle: StrokeStyle, isAntialiased: Bool, background: Background) {
    self.shape = shape
    _view = _ApxLayered(content: _ShapeView(shape: _StrokedShape(shape: shape.inset(by: strokeStyle.lineWidth / 2), style: strokeStyle), style: style, fillStyle: FillStyle(antialiased: isAntialiased)), modifier: _BackgroundModifier(background: background))
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxLayered(v._view, old, cx) }
}

extension Shape {
  @_disfavoredOverload nonisolated public func fill<S: ShapeStyle>(_ content: S, style: FillStyle = FillStyle()) -> some View { _ShapeView(shape: self, style: content, fillStyle: style) }
  @available(iOS 17, *) nonisolated public func fill<S: ShapeStyle>(_ content: S = .foreground, style: FillStyle = FillStyle()) -> _ShapeView<Self, S> { _ShapeView(shape: self, style: content, fillStyle: style) }
  @_disfavoredOverload nonisolated public func fill(style: FillStyle = FillStyle()) -> some View { _ShapeView(shape: self, style: ForegroundStyle(), fillStyle: style) }
  @_disfavoredOverload nonisolated public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle) -> some View { stroke(style: style).fill(content) }
  @_disfavoredOverload nonisolated public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1) -> some View { stroke(content, style: StrokeStyle(lineWidth: lineWidth)) }
  nonisolated public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> { StrokeShapeView(shape: self, style: content, strokeStyle: style, isAntialiased: antialiased, background: EmptyView()) }
  nonisolated public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> { stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased) }
}
extension InsettableShape {
  @_disfavoredOverload nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool = true) -> some View { inset(by: style.lineWidth / 2).stroke(style: style).fill(content, style: FillStyle(antialiased: antialiased)) }
  @_disfavoredOverload nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> some View { inset(by: lineWidth / 2).stroke(lineWidth: lineWidth).fill(content, style: FillStyle(antialiased: antialiased)) }
  nonisolated public func strokeBorder(style: StrokeStyle, antialiased: Bool = true) -> some View { strokeBorder(ForegroundStyle(), style: style, antialiased: antialiased) }
  nonisolated public func strokeBorder(lineWidth: CGFloat = 1, antialiased: Bool = true) -> some View { strokeBorder(ForegroundStyle(), lineWidth: lineWidth, antialiased: antialiased) }
  @available(iOS 17, *) nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, style: StrokeStyle, antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> { StrokeBorderShapeView(shape: self, style: content, strokeStyle: style, isAntialiased: antialiased, background: EmptyView()) }
  @available(iOS 17, *) nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> { StrokeBorderShapeView(shape: self, style: content, strokeStyle: StrokeStyle(lineWidth: lineWidth), isAntialiased: antialiased, background: EmptyView()) }
}
extension ShapeView {
  nonisolated public func fill<S: ShapeStyle>(_ content: S = .foreground, style: FillStyle = FillStyle()) -> FillShapeView<Content, S, Self> { FillShapeView(shape: MainActor.assumeIsolated { shape }, style: content, fillStyle: style, background: self) }
  nonisolated public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool = true) -> StrokeShapeView<Content, S, Self> { StrokeShapeView(shape: MainActor.assumeIsolated { shape }, style: content, strokeStyle: style, isAntialiased: antialiased, background: self) }
  nonisolated public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeShapeView<Content, S, Self> { stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased) }
}
extension ShapeView where Content: InsettableShape {
  nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, style: StrokeStyle, antialiased: Bool = true) -> StrokeBorderShapeView<Content, S, Self> { StrokeBorderShapeView(shape: MainActor.assumeIsolated { shape }, style: content, strokeStyle: style, isAntialiased: antialiased, background: self) }
  nonisolated public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeBorderShapeView<Content, S, Self> { strokeBorder(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased) }
}
#endif

// Shapes: their outlines, and shapes that are made of others.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public protocol Shape: Sendable, Animatable, View {
  func path(in rect: CGRect) -> Path
  static var role: ShapeRole { get }
  var layoutDirectionBehavior: LayoutDirectionBehavior { get }
  func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
}
extension Shape {
  public static var role: ShapeRole { .fill }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { CGSize(width: proposal.width ?? 10, height: proposal.height ?? 10) }
  public var body: _ShapeView<Self, ForegroundStyle> { _ShapeView(shape: self, style: ForegroundStyle()) }
  public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { _apxNotRun("Shape._makeView") }
  public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { _apxNotRun("Shape._makeViewList") }
}
public protocol InsettableShape: Shape {
  associatedtype InsetShape: InsettableShape
  func inset(by amount: CGFloat) -> InsetShape
}
public enum RoundedCornerStyle: Hashable, Sendable { case circular, continuous }
public enum ShapeRole: Hashable, Sendable { case fill, stroke, separator }

extension CGRect {
  /// Never inside out: a shape that is inset by more than it has is empty.
  func inset(_ a: CGFloat) -> CGRect { CGRect(x: min(minX + a, midX), y: min(minY + a, midY), width: max(0, width - 2 * a), height: max(0, height - 2 * a)) }
}
private func square(_ r: CGRect) -> CGRect { let d = min(r.width, r.height); return CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d) }

@frozen public struct Rectangle: InsettableShape {
  @inlinable public init() {}
  public func path(in rect: CGRect) -> Path { Path(rect) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }
  @frozen public struct _Inset: InsettableShape {                                // LAYOUT: probed
    @usableFromInline var amount: CGFloat
    public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    public func path(in rect: CGRect) -> Path { Path(rect.inset(amount)) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: self.amount + amount) }
  }
}
@frozen public struct Circle: InsettableShape {
  @inlinable public init() {}
  public func path(in rect: CGRect) -> Path { Path(ellipseIn: square(rect)) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }
  /// UNDOCUMENTED: a square, by what the documentation says the method is for.
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
    let s = min(proposal.width ?? proposal.height ?? 10, proposal.height ?? proposal.width ?? 10)
    return CGSize(width: s, height: s)
  }
  @frozen public struct _Inset: InsettableShape {                                // LAYOUT: probed
    @usableFromInline var amount: CGFloat
    public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    public func path(in rect: CGRect) -> Path { Path(ellipseIn: square(rect).inset(amount)) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: self.amount + amount) }
    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { Circle().sizeThatFits(proposal) }
  }
}
@frozen public struct Ellipse: InsettableShape {
  @inlinable public init() {}
  public func path(in rect: CGRect) -> Path { Path(ellipseIn: rect) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }
  @frozen public struct _Inset: InsettableShape {                                // LAYOUT: probed
    @usableFromInline var amount: CGFloat
    public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    public func path(in rect: CGRect) -> Path { Path(ellipseIn: rect.inset(amount)) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: self.amount + amount) }
  }
}
public struct Capsule: InsettableShape {
  public var style: RoundedCornerStyle
  public init(style: RoundedCornerStyle = .continuous) { self.style = style }
  public func path(in rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2, style: style) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }
  @frozen public struct _Inset: InsettableShape {                                // LAYOUT: probed
    @usableFromInline var amount: CGFloat
    public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    public func path(in rect: CGRect) -> Path { Capsule().path(in: rect.inset(amount)) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: self.amount + amount) }
  }
}
public struct RoundedRectangle: InsettableShape {
  public var cornerSize: CGSize
  public var style: RoundedCornerStyle
  public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) { self.cornerSize = cornerSize; self.style = style }
  public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { self.init(cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style) }
  public var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(cornerSize.width, cornerSize.height) } set { cornerSize = CGSize(width: newValue.first, height: newValue.second) } }
  public func path(in rect: CGRect) -> Path {
    let k = cornerSize.width == cornerSize.height ? min(cornerSize.width, min(rect.width, rect.height) / 2) : nil
    return Path(roundedRect: rect, cornerSize: k.map { CGSize(width: $0, height: $0) } ?? cornerSize, style: style)
  }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(base: self, amount: amount) }
  public struct _Inset: InsettableShape {
    var base: RoundedRectangle, amount: CGFloat
    public var animatableData: AnimatablePair<RoundedRectangle.AnimatableData, CGFloat> { get { .init(base.animatableData, amount) } set { base.animatableData = newValue.first; amount = newValue.second } }
    public func path(in rect: CGRect) -> Path {
      var b = base; b.cornerSize = CGSize(width: max(0, b.cornerSize.width - amount), height: max(0, b.cornerSize.height - amount))
      return b.path(in: rect.inset(amount))
    }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(base: base, amount: self.amount + amount) }
  }
}
@frozen public struct RectangleCornerRadii: Equatable, Animatable, Sendable {    // LAYOUT: probed
  public var topLeading: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat, topTrailing: CGFloat
  @inlinable public init(topLeading: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0, topTrailing: CGFloat = 0) {
    self.topLeading = topLeading; self.bottomLeading = bottomLeading; self.bottomTrailing = bottomTrailing; self.topTrailing = topTrailing
  }
  public init(topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat) { self.init(topLeading: topLeft, bottomLeading: bottomLeft, bottomTrailing: bottomRight, topTrailing: topRight) }
  public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(.init(topLeading, bottomLeading), .init(bottomTrailing, topTrailing)) }
    set { topLeading = newValue.first.first; bottomLeading = newValue.first.second; bottomTrailing = newValue.second.first; topTrailing = newValue.second.second }
  }
  func less(_ a: CGFloat) -> Self { .init(topLeading: max(0, topLeading - a), bottomLeading: max(0, bottomLeading - a), bottomTrailing: max(0, bottomTrailing - a), topTrailing: max(0, topTrailing - a)) }
}
public struct UnevenRoundedRectangle: InsettableShape {
  public var cornerRadii: RectangleCornerRadii
  public var style: RoundedCornerStyle
  public init(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) { self.cornerRadii = cornerRadii; self.style = style }
  public init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) {
    self.init(cornerRadii: RectangleCornerRadii(topLeading: topLeadingRadius, bottomLeading: bottomLeadingRadius, bottomTrailing: bottomTrailingRadius, topTrailing: topTrailingRadius), style: style)
  }
  public var animatableData: RectangleCornerRadii.AnimatableData { get { cornerRadii.animatableData } set { cornerRadii.animatableData = newValue } }
  public func path(in rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadii: cornerRadii, style: style) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(base: self, amount: amount) }
  public struct _Inset: InsettableShape {
    var base: UnevenRoundedRectangle, amount: CGFloat
    public var animatableData: AnimatablePair<UnevenRoundedRectangle.AnimatableData, CGFloat> { get { .init(base.animatableData, amount) } set { base.animatableData = newValue.first; amount = newValue.second } }
    public func path(in rect: CGRect) -> Path { Path(roundedRect: rect.inset(amount), cornerRadii: base.cornerRadii.less(amount), style: base.style) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(base: base, amount: self.amount + amount) }
  }
}

/// The outline of the nearest `containerShape(_:)`, inset by how far its place is from that of the container; a rectangle where there is none.
@frozen public struct ContainerRelativeShape: InsettableShape {
  @inlinable public init() {}
  /// Where the place is not known: as if it were all of the container.
  public func path(in rect: CGRect) -> Path { Path(rect) }
  public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: amount) }
  @frozen public struct _Inset: InsettableShape {                                // LAYOUT: probed
    @usableFromInline var amount: CGFloat
    public var animatableData: CGFloat { get { amount } set { amount = newValue } }
    public func path(in rect: CGRect) -> Path { Path(rect.inset(amount)) }
    public func inset(by amount: CGFloat) -> _Inset { _Inset(amount: self.amount + amount) }
  }
}
extension ContainerRelativeShape: _ApxPlacedShape { func path(in r: CGRect, at n: _ApxNode) -> Path { n.context.environment.containerShape?.path(in: r, at: n, by: 0) ?? path(in: r) } }
extension ContainerRelativeShape._Inset: _ApxPlacedShape { func path(in r: CGRect, at n: _ApxNode) -> Path { n.context.environment.containerShape?.path(in: r.inset(amount), at: n, by: amount) ?? path(in: r) } }

/// A shape whose outline depends on where it is.
protocol _ApxPlacedShape { func path(in r: CGRect, at n: _ApxNode) -> Path }
final class _ApxContainerShape {
  let outline: (CGRect, CGFloat) -> Path, corners: ((CGSize) -> RoundedRectangularShapeCorners?)?
  weak var node: _ApxNode?
  init<S: InsettableShape>(_ s: S) { outline = { s.inset(by: $1).path(in: $0) }; corners = (s as? any RoundedRectangularShape).map { s in { s.corners(in: $0) } } }
  func path(in r: CGRect, at n: _ApxNode, by: CGFloat) -> Path {
    guard let node, let all = node.placeInHost, let own = n.placeInHost else { return outline(r, 0) }
    // UNDOCUMENTED: how the distance counts. Here the smallest of the four; the outline is the container's, inset by it, at the size of the place.
    let d = max(0, by + min(own.minX - all.minX, all.maxX - own.maxX, own.minY - all.minY, all.maxY - own.maxY))
    return outline(r.insetBy(dx: -d, dy: -d), d)
  }
}
extension EnvironmentValues {
  private enum Container {}
  var containerShape: _ApxContainerShape? { get { self[_ApxKey(Container.self, nil)] } set { self[_ApxKey(Container.self, nil)] = newValue } }
}
public struct _ContainerShapeModifier<S: InsettableShape>: ViewModifier {
  public typealias Body = Never
  public var shape: S
  public init(shape: S) { self.shape = shape }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = _ApxEnvironmentNode.make(m, c, old, cx) { $0.containerShape = _ApxContainerShape(m.shape) }
    (n as! _ApxEnvironmentNode<Self>).inner.containerShape?.node = n
    return n
  }
}
/// The same for a shape that knows its corners, which is another function of its own since 26.
public struct _ContainerRoundedRectangularShapeModifier<S: RoundedRectangularShape>: ViewModifier {
  public typealias Body = Never
  public var shape: S
  public init(shape: S) { self.shape = shape }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = _ApxEnvironmentNode.make(m, c, old, cx) { $0.containerShape = _ApxContainerShape(m.shape) }
    (n as! _ApxEnvironmentNode<Self>).inner.containerShape?.node = n
    return n
  }
}
extension View {
  nonisolated public func containerShape<T: InsettableShape>(_ shape: T) -> some View { modifier(_ContainerShapeModifier(shape: shape)) }
}
extension _ApxNode {
  /// In the coordinates of the host's view, while the tree is being laid out or after. Views inside a scroll view count from its content.
  var placeInHost: CGRect? { alone?.placeInHost ?? frame.map(fromHere) }
  func fromHere(_ r: CGRect) -> CGRect {
    var r = r, n = above
    while let x = n { if x.view != nil, let f = x.frame { r.origin.x += f.origin.x; r.origin.y += f.origin.y }; n = x.above }
    return r
  }
}

@frozen public struct AnyShape: Shape {                                          // LAYOUT: probed
  @usableFromInline class Box {
    func path(in r: CGRect, at n: _ApxNode?) -> Path { fatalError() }
    func size(_ p: ProposedViewSize) -> CGSize { fatalError() }
    var direction: LayoutDirectionBehavior { fatalError() }
    func isSame(_ o: Box) -> Bool { false }
  }
  final class Of<S: Shape>: Box {
    let shape: S
    init(_ s: S) { shape = s }
    override func path(in r: CGRect, at n: _ApxNode?) -> Path { if let n, let p = shape as? _ApxPlacedShape { return p.path(in: r, at: n) }; return shape.path(in: r) }
    override func size(_ p: ProposedViewSize) -> CGSize { shape.sizeThatFits(p) }
    override var direction: LayoutDirectionBehavior { shape.layoutDirectionBehavior }
    override func isSame(_ o: Box) -> Bool { (o as? Of<S>).map { _apxSame($0.shape, shape) } ?? false }
  }
  @usableFromInline var _box: Box
  public init<S: Shape>(_ shape: S) { _box = (shape as? AnyShape)?._box ?? Of(shape) }
  public func path(in rect: CGRect) -> Path { _box.path(in: rect, at: nil) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { _box.size(proposal) }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { _box.direction }
}
extension AnyShape: _ApxPlacedShape { func path(in r: CGRect, at n: _ApxNode) -> Path { _box.path(in: r, at: n) } }
extension AnyShape: _ApxComparable { static func same(_ a: AnyShape, _ b: AnyShape) -> Bool { a._box.isSame(b._box) } }
extension Path: Shape { public func path(in rect: CGRect) -> Path { self } }

// MARK: Shapes made of others

@frozen public struct OffsetShape<Content: Shape>: Shape {                       // LAYOUT: probed
  public var shape: Content
  public var offset: CGSize
  @inlinable public init(shape: Content, offset: CGSize) { self.shape = shape; self.offset = offset }
  public var animatableData: AnimatablePair<Content.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(shape.animatableData, .init(offset.width, offset.height)) }
    set { shape.animatableData = newValue.first; offset = CGSize(width: newValue.second.first, height: newValue.second.second) }
  }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).offsetBy(dx: offset.width, dy: offset.height) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
}
@frozen public struct RotatedShape<Content: Shape>: Shape {                      // LAYOUT: probed
  public var shape: Content
  public var angle: Angle
  public var anchor: UnitPoint
  @inlinable public init(shape: Content, angle: Angle, anchor: UnitPoint = .center) { self.shape = shape; self.angle = angle; self.anchor = anchor }
  public var animatableData: AnimatablePair<Content.AnimatableData, AnimatablePair<Double, AnimatablePair<CGFloat, CGFloat>>> {
    get { .init(shape.animatableData, .init(angle.radians, .init(anchor.x, anchor.y))) }
    set { shape.animatableData = newValue.first; angle.radians = newValue.second.first; anchor = UnitPoint(x: newValue.second.second.first, y: newValue.second.second.second) }
  }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).applying(CGAffineTransform(rotationAngle: CGFloat(angle.radians)).around(anchor, in: rect)) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
}
@frozen public struct ScaledShape<Content: Shape>: Shape {                       // LAYOUT: probed
  public var shape: Content
  public var scale: CGSize
  public var anchor: UnitPoint
  @inlinable public init(shape: Content, scale: CGSize, anchor: UnitPoint = .center) { self.shape = shape; self.scale = scale; self.anchor = anchor }
  public var animatableData: AnimatablePair<Content.AnimatableData, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>> {
    get { .init(shape.animatableData, .init(.init(scale.width, scale.height), .init(anchor.x, anchor.y))) }
    set { shape.animatableData = newValue.first; scale = CGSize(width: newValue.second.first.first, height: newValue.second.first.second); anchor = UnitPoint(x: newValue.second.second.first, y: newValue.second.second.second) }
  }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).applying(CGAffineTransform(scaleX: scale.width, y: scale.height).around(anchor, in: rect)) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
}
@frozen public struct TransformedShape<Content: Shape>: Shape {                  // LAYOUT: probed
  public var shape: Content
  public var transform: CGAffineTransform
  @inlinable public init(shape: Content, transform: CGAffineTransform) { self.shape = shape; self.transform = transform }
  public var animatableData: Content.AnimatableData { get { shape.animatableData } set { shape.animatableData = newValue } }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).applying(transform) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
}
@frozen public struct _TrimmedShape<S: Shape>: Shape {                           // LAYOUT: probed
  public var shape: S
  public var startFraction: CGFloat
  public var endFraction: CGFloat
  @inlinable public init(shape: S, startFraction: CGFloat = 0, endFraction: CGFloat = 1) { self.shape = shape; self.startFraction = startFraction; self.endFraction = endFraction }
  public var animatableData: AnimatablePair<S.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(shape.animatableData, .init(startFraction, endFraction)) }
    set { shape.animatableData = newValue.first; startFraction = newValue.second.first; endFraction = newValue.second.second }
  }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).trimmedPath(from: startFraction, to: endFraction) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
}
@frozen public struct _SizedShape<S: Shape>: Shape {                             // LAYOUT: probed
  public var shape: S
  public var size: CGSize
  @inlinable public init(shape: S, size: CGSize) { self.shape = shape; self.size = size }
  public var animatableData: AnimatablePair<S.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(shape.animatableData, .init(size.width, size.height)) }
    set { shape.animatableData = newValue.first; size = CGSize(width: newValue.second.first, height: newValue.second.second) }
  }
  public func path(in rect: CGRect) -> Path { shape.path(in: CGRect(origin: rect.origin, size: size)) }
}
@frozen public struct StrokeStyle: Equatable, Animatable, Sendable {             // LAYOUT: probed
  public var lineWidth: CGFloat
  public var lineCap: CGLineCap
  public var lineJoin: CGLineJoin
  public var miterLimit: CGFloat
  public var dash: [CGFloat]
  public var dashPhase: CGFloat
  public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
    self.lineWidth = lineWidth; self.lineCap = lineCap; self.lineJoin = lineJoin; self.miterLimit = miterLimit; self.dash = dash; self.dashPhase = dashPhase
  }
  public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(lineWidth, .init(miterLimit, dashPhase)) }
    set { lineWidth = newValue.first; miterLimit = newValue.second.first; dashPhase = newValue.second.second }
  }
}
@frozen public struct FillStyle: Equatable, Sendable {                           // LAYOUT: probed
  public var isEOFilled: Bool
  public var isAntialiased: Bool
  @inlinable public init(eoFill: Bool = false, antialiased: Bool = true) { isEOFilled = eoFill; isAntialiased = antialiased }
}
@frozen public struct _StrokedShape<S: Shape>: Shape {                           // LAYOUT: probed
  public var shape: S
  public var style: StrokeStyle
  @inlinable public init(shape: S, style: StrokeStyle) { self.shape = shape; self.style = style }
  public static var role: ShapeRole { .stroke }
  public var animatableData: AnimatablePair<S.AnimatableData, StrokeStyle.AnimatableData> { get { .init(shape.animatableData, style.animatableData) } set { shape.animatableData = newValue.first; style.animatableData = newValue.second } }
  public func path(in rect: CGRect) -> Path { shape.path(in: rect).strokedPath(style) }
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }
  public var layoutDirectionBehavior: LayoutDirectionBehavior { shape.layoutDirectionBehavior }
}
extension CGAffineTransform {
  func around(_ a: UnitPoint, in r: CGRect) -> CGAffineTransform { around(CGPoint(x: r.minX + a.x * r.width, y: r.minY + a.y * r.height)) }
  func around(_ p: CGPoint) -> CGAffineTransform { CGAffineTransform(translationX: -p.x, y: -p.y).concatenating(self).concatenating(CGAffineTransform(translationX: p.x, y: p.y)) }
}

extension Shape {
  nonisolated public func trim(from startFraction: CGFloat = 0, to endFraction: CGFloat = 1) -> some Shape { _TrimmedShape(shape: self, startFraction: startFraction, endFraction: endFraction) }
  nonisolated public func size(_ size: CGSize) -> some Shape { _SizedShape(shape: self, size: size) }
  nonisolated public func size(width: CGFloat, height: CGFloat) -> some Shape { _SizedShape(shape: self, size: CGSize(width: width, height: height)) }
  nonisolated public func rotation(_ angle: Angle, anchor: UnitPoint = .center) -> RotatedShape<Self> { RotatedShape(shape: self, angle: angle, anchor: anchor) }
  nonisolated public func scale(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> ScaledShape<Self> { ScaledShape(shape: self, scale: CGSize(width: x, height: y), anchor: anchor) }
  nonisolated public func scale(_ scale: CGFloat, anchor: UnitPoint = .center) -> ScaledShape<Self> { self.scale(x: scale, y: scale, anchor: anchor) }
  nonisolated public func offset(_ offset: CGSize) -> OffsetShape<Self> { OffsetShape(shape: self, offset: offset) }
  nonisolated public func offset(_ offset: CGPoint) -> OffsetShape<Self> { OffsetShape(shape: self, offset: CGSize(width: offset.x, height: offset.y)) }
  nonisolated public func offset(x: CGFloat = 0, y: CGFloat = 0) -> OffsetShape<Self> { OffsetShape(shape: self, offset: CGSize(width: x, height: y)) }
  nonisolated public func transform(_ transform: CGAffineTransform) -> TransformedShape<Self> { TransformedShape(shape: self, transform: transform) }
  nonisolated public func stroke(style: StrokeStyle) -> some Shape { _StrokedShape(shape: self, style: style) }
  nonisolated public func stroke(lineWidth: CGFloat = 1) -> some Shape { stroke(style: StrokeStyle(lineWidth: lineWidth)) }
}
extension OffsetShape: InsettableShape where Content: InsettableShape { public func inset(by amount: CGFloat) -> OffsetShape<Content.InsetShape> { OffsetShape<Content.InsetShape>(shape: shape.inset(by: amount), offset: offset) } }
extension RotatedShape: InsettableShape where Content: InsettableShape { public func inset(by amount: CGFloat) -> RotatedShape<Content.InsetShape> { RotatedShape<Content.InsetShape>(shape: shape.inset(by: amount), angle: angle, anchor: anchor) } }

extension Shape where Self == Rectangle { @inlinable public static var rect: Rectangle { Rectangle() } }
extension Shape where Self == Capsule { @inlinable public static var capsule: Capsule { Capsule() } }
extension Shape where Self == Circle { @inlinable public static var circle: Circle { Circle() } }
extension Shape where Self == Ellipse { @inlinable public static var ellipse: Ellipse { Ellipse() } }
extension Shape where Self == ContainerRelativeShape { @inlinable public static var containerRelative: ContainerRelativeShape { ContainerRelativeShape() } }
extension Shape where Self == UnevenRoundedRectangle {
  @inlinable public static func rect(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) -> UnevenRoundedRectangle { UnevenRoundedRectangle(cornerRadii: cornerRadii, style: style) }
}
#endif

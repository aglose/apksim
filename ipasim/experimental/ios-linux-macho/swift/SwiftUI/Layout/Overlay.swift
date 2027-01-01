// What is drawn behind a view or in front of it, and has no say in its size: `background` and `overlay` in all their forms.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A second tree around an element, which is offered the element's size and stands in it by the alignment.
final class _ApxLayerWrapper: _ApxWrapper {
  let isBehind: Bool
  init(behind: Bool, _ e: _ApxNode, _ cx: _ApxContext) { isBehind = behind; super.init(e, cx) }
  func show<V: View>(_ v: V, _ a: Alignment) {
    let was = children.first, n = _ApxLayoutNode.make(ZStackLayout(alignment: a), v, was, context)
    alignment = a
    if n !== was { children = [n]; sizeChanged(); n.viewsChanged() }
  }
  private var alignment = Alignment.center
  override var drawn: [_ApxNode] { isBehind ? children + [inside] : [inside] + children }
  override func arrange(_ r: CGRect) {
    super.arrange(r)
    let p = ProposedViewSize(r.size)
    for c in children {
      let d = ViewDimensions(node: c, size: c.size(p)), own = ViewDimensions(node: inside, size: r.size)
      var x = own[alignment.horizontal] - d[alignment.horizontal]
      if context.environment.layoutDirection == .rightToLeft { x = r.width - x - d.width }
      c.place(CGRect(x: r.origin.x + x, y: r.origin.y + own[alignment.vertical] - d[alignment.vertical], width: d.width, height: d.height), p)
    }
  }
  static func make<M, V: View, C: View>(_ m: M, behind: Bool, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ a: Alignment, _ layer: @escaping (M) -> V) -> _ApxNode {
    _ApxEachNode<M, _ApxLayerWrapper>.make(m, c, old, cx, new: { _ApxLayerWrapper(behind: behind, $0, $1) }, tune: { w, m in w.show(layer(m), a) })
  }
}

@frozen public struct _BackgroundModifier<Background: View>: ViewModifier {      // LAYOUT: probed
  public typealias Body = Never
  public var background: Background
  public var alignment: Alignment
  @inlinable public init(background: Background, alignment: Alignment = .center) { self.background = background; self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayerWrapper.make(m, behind: true, c, old, cx, m.alignment) { $0.background } }
}
@frozen public struct _OverlayModifier<Overlay: View>: ViewModifier {            // LAYOUT: probed
  public typealias Body = Never
  public var overlay: Overlay
  public var alignment: Alignment
  @inlinable public init(overlay: Overlay, alignment: Alignment = .center) { self.overlay = overlay; self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayerWrapper.make(m, behind: false, c, old, cx, m.alignment) { $0.overlay } }
}
extension View {
  public func background<T>(alignment: Alignment = .center, @ViewBuilder content: () -> T) -> some View where T: View { modifier(_BackgroundModifier(background: content(), alignment: alignment)) }
  @_disfavoredOverload public func background<T>(_ value: T, alignment: Alignment = .center) -> some View where T: View { modifier(_BackgroundModifier(background: value, alignment: alignment)) }
  public func overlay<T>(alignment: Alignment = .center, @ViewBuilder content: () -> T) -> some View where T: View { modifier(_OverlayModifier(overlay: content(), alignment: alignment)) }
  @_disfavoredOverload public func overlay<T>(_ value: T, alignment: Alignment = .center) -> some View where T: View { modifier(_OverlayModifier(overlay: value, alignment: alignment)) }
}

// MARK: Styles. Without a shape they go under the safe area where the view touches it.

#if canImport(UIKit)
/// Before a background, whose material what is on it can ask the environment for.
private func _apxOver<S: ShapeStyle, C: View, M, V: View>(_ s: S, _ c: C, _ m: M, _ old: _ApxNode?, _ cx: _ApxContext, _ layer: @escaping (M) -> V) -> _ApxNode {
  guard S.self == Material.self else { return _ApxLayerWrapper.make(m, behind: true, c, old, cx, .center, layer) }
  return _ApxLayerWrapper.make(m, behind: true, c.environment(\.backgroundMaterial, s as? Material), old, cx, .center, layer)
}
/// A style that fills the room. A single colour needs no shape.
struct _ApxStyleView<S: ShapeStyle>: View {
  typealias Body = Never
  var style: S
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let f = S._apxFill(v.style, cx.environment, level: 0)
    if !f.isOneColor { return _ShapeView<Rectangle, S>._apxNode(_ShapeView(shape: Rectangle(), style: v.style), old, cx) }
    let n = old as? _ApxFillNode ?? _ApxFillNode(cx)
    n.context = cx; n.show(f); return n
  }
}
extension _ApxFill {
  fileprivate var isOneColor: Bool {
    switch self {
    case .color, .native: return true
    case .opacity(_, let f): return f.isOneColor
    default: return false
    }
  }
}
extension View {
  public func background<T>(_ value: T, ignoresSafeAreaEdges: Edge.Set = .all) -> some View where T: ShapeStyle { modifier(_BackgroundStyleModifier(style: value, ignoresSafeAreaEdges: ignoresSafeAreaEdges)) }
  public func background<T, U>(_ value: T, in shape: U, fillStyle: FillStyle = FillStyle()) -> some View where T: ShapeStyle, U: InsettableShape { modifier(_InsettableBackgroundShapeModifier(style: value, shape: shape, fillStyle: fillStyle)) }
  public func background<T, U>(_ value: T, in shape: U, fillStyle: FillStyle = FillStyle()) -> some View where T: ShapeStyle, U: Shape { modifier(_BackgroundShapeModifier(style: value, shape: shape, fillStyle: fillStyle)) }
}
/// The edges are those of the whole safe area, so a background goes on under the keyboard as well.
@frozen public struct _BackgroundStyleModifier<Style: ShapeStyle>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var style: Style
  @usableFromInline var ignoresSafeAreaEdges: Edge.Set
  @inlinable init(style: Style, ignoresSafeAreaEdges: Edge.Set) { self.style = style; self.ignoresSafeAreaEdges = ignoresSafeAreaEdges }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _apxOver(m.style, c, m, old, cx) { _ApxStyleView(style: $0.style).modifier(_SafeAreaRegionsIgnoringLayout(regions: .all, edges: $0.ignoresSafeAreaEdges)) }
  }
}
@frozen public struct _OverlayStyleModifier<Style: ShapeStyle>: ViewModifier {   // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var style: Style
  @usableFromInline var ignoresSafeAreaEdges: Edge.Set
  init(style: Style, ignoresSafeAreaEdges: Edge.Set) { self.style = style; self.ignoresSafeAreaEdges = ignoresSafeAreaEdges }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxLayerWrapper.make(m, behind: false, c, old, cx, .center) { _ApxStyleView(style: $0.style).modifier(_SafeAreaRegionsIgnoringLayout(regions: .all, edges: $0.ignoresSafeAreaEdges)) }
  }
}
@frozen public struct _BackgroundShapeModifier<Style: ShapeStyle, Bounds: Shape>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var style: Style
  public var shape: Bounds
  public var fillStyle: FillStyle
  @inlinable public init(style: Style, shape: Bounds, fillStyle: FillStyle) { self.style = style; self.shape = shape; self.fillStyle = fillStyle }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _apxOver(m.style, c, m, old, cx) { _ShapeView(shape: $0.shape, style: $0.style, fillStyle: $0.fillStyle) }
  }
}
/// What an app has for `overlay(_:in:)` has these fields (LayoutProbe). The name is a guess, after the one for the background.
@frozen public struct _OverlayShapeModifier<Style: ShapeStyle, Bounds: Shape>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var style: Style
  public var shape: Bounds
  public var fillStyle: FillStyle
  @inlinable public init(style: Style, shape: Bounds, fillStyle: FillStyle) { self.style = style; self.shape = shape; self.fillStyle = fillStyle }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxLayerWrapper.make(m, behind: false, c, old, cx, .center) { _ShapeView(shape: $0.shape, style: $0.style, fillStyle: $0.fillStyle) }
  }
}
@frozen public struct _InsettableBackgroundShapeModifier<Style: ShapeStyle, Bounds: InsettableShape>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var style: Style
  public var shape: Bounds
  public var fillStyle: FillStyle
  @inlinable public init(style: Style, shape: Bounds, fillStyle: FillStyle) { self.style = style; self.shape = shape; self.fillStyle = fillStyle }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxLayerWrapper.make(m, behind: true, c, old, cx, .center) { _ShapeView(shape: $0.shape, style: $0.style, fillStyle: $0.fillStyle) }
  }
}
#endif

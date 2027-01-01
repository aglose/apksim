// Glass effects that belong together: one that takes the place of another, and several that are one shape.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// What `glassEffectID` or `glassEffectUnion` says of the effects inside.
struct _ApxGlassName: Hashable { var id: AnyHashable, space: Namespace.ID }
/// The part of a view in the shape of its union.
struct _ApxGlassPart { let name: _ApxGlassName, glass: Glass, shape: AnyShape, place: Anchor<CGRect> }
enum _ApxGlassParts: PreferenceKey {
  static var defaultValue: [_ApxGlassPart] { [] }
  static func reduce(value: inout [_ApxGlassPart], nextValue: () -> [_ApxGlassPart]) { value += nextValue() }
}
extension EnvironmentValues {
  private enum ID {}
  private enum Union {}
  private enum Container {}
  private enum Field {}
  var glassField: _ApxGlassField? { get { self[_ApxKey(Field.self, nil)] } set { self[_ApxKey(Field.self, nil)] = newValue } }
  var glassID: _ApxGlassName? { get { self[_ApxKey(ID.self, nil)] } set { self[_ApxKey(ID.self, nil)] = newValue } }
  var glassUnion: _ApxGlassName? { get { self[_ApxKey(Union.self, nil)] } set { self[_ApxKey(Union.self, nil)] = newValue } }
  /// There is a container around, which draws the unions.
  var isInGlassContainer: Bool { get { self[_ApxKey(Container.self, false)] } set { self[_ApxKey(Container.self, false)] = newValue } }
}
/// The glass itself.
struct _ApxGlassPlate: View {
  let glass: Glass, shape: AnyShape
  var body: some View {
    ZStack {
      shape.fill(glass.kind == .clear ? Material.ultraThin : Material.thin)
      if let c = glass.color { shape.fill(c.opacity(0.7)) }
      shape.stroke(Color.white.opacity(0.4), lineWidth: 0.5)
    }
  }
}
/// Where the shapes of a container are now, on the screen.
@MainActor final class _ApxGlassField {
  var spacing: CGFloat = 0, frames: [UUID: CGRect] = [:]
  /// The nearest other shape to the one at `r`, if it is not farther away than the container's spacing.
  func neighbor(of r: CGRect) -> CGRect? {
    func gap(_ o: CGRect) -> CGFloat { hypot(max(0, o.minX - r.maxX, r.minX - o.maxX), max(0, o.minY - r.maxY, r.minY - o.maxY)) }
    return frames.values.filter { abs($0.midX - r.midX) + abs($0.midY - r.midY) > 1 && gap($0) <= spacing + 0.5 }.min { (gap($0), $0.minX, $0.minY) < (gap($1), $1.minX, $1.minY) }
  }
}
private struct _ApxGlassPlaced: ViewModifier {
  @Environment(\.glassField) private var field
  @State private var id = UUID()
  func body(content: Content) -> some View {
    if let field {
      content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { field.frames[id] = $0 }.onDisappear { field.frames[id] = nil }
    } else { content }
  }
}
/// Behind one view: its own plate, or its part in a union.
struct _ApxGlassBack: View {
  let glass: Glass, shape: AnyShape
  @Environment(\.glassID) private var id
  @Environment(\.glassUnion) private var union
  @Environment(\.isInGlassContainer) private var isInContainer
  var body: some View { plate.modifier(_ApxGlassPlaced()) }
  @ViewBuilder private var plate: some View {
    if glass.kind == .identity { EmptyView() } else if let union, isInContainer {
      Color.clear.anchorPreference(key: _ApxGlassParts.self, value: .bounds) { [_ApxGlassPart(name: union, glass: glass, shape: shape, place: $0)] }
    } else if let id {
      _ApxGlassPlate(glass: glass, shape: shape).matchedGeometryEffect(id: id.id, in: id.space)
    } else { _ApxGlassPlate(glass: glass, shape: shape) }
  }
}
/// Behind all of a container: a plate for each union, as large as its parts together. As documented, those of one shape and one glass.
struct _ApxGlassUnions: View {
  let parts: [_ApxGlassPart]
  private struct Whole: Identifiable { let id: Int, part: _ApxGlassPart; var rect: CGRect }
  private func wholes(_ g: GeometryProxy) -> [Whole] {
    var all: [Whole] = []
    for p in parts {
      let r = g[p.place]
      if let i = all.firstIndex(where: { $0.part.name == p.name && $0.part.glass == p.glass && _apxSame($0.part.shape, p.shape) }) { all[i].rect = all[i].rect.union(r) }
      else { all.append(Whole(id: all.count, part: p, rect: r)) }
    }
    return all
  }
  var body: some View {
    GeometryReader { g in
      ForEach(wholes(g)) { w in
        _ApxGlassPlate(glass: w.part.glass, shape: w.part.shape).frame(width: w.rect.width, height: w.rect.height).offset(x: w.rect.minX, y: w.rect.minY)
      }
    }
  }
}
/// UNDOCUMENTED: shapes within `spacing` do not flow together here; it only says which of them one that comes or goes can come out of. Without it, that is
/// as far as a stack sets views apart.
public struct GlassEffectContainer<Content: View>: View {
  var spacing: CGFloat?, content: Content
  public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { self.spacing = spacing; self.content = content() }
  @State private var field = _ApxGlassField()
  public var body: some View {
    let _ = field.spacing = spacing ?? 8
    content.environment(\.isInGlassContainer, true).environment(\.glassField, field)
      .backgroundPreferenceValue(_ApxGlassParts.self) { p in if !p.isEmpty { _ApxGlassUnions(parts: p) } }
      .transformPreference(_ApxGlassParts.self) { $0 = [] }
  }
}
extension GlassEffectTransition {
  public static var materialize: GlassEffectTransition { GlassEffectTransition(_apx: _ApxToken("materialize")) }
  public static var identity: GlassEffectTransition { GlassEffectTransition(_apx: _ApxToken("identity")) }
  public static var matchedGeometry: GlassEffectTransition { GlassEffectTransition(_apx: _ApxToken("matchedGeometry")) }
}
extension View {
  /// Of two effects with one name the one that comes starts where the other one was.
  nonisolated public func glassEffectID(_ id: (some Hashable & Sendable)?, in namespace: Namespace.ID) -> some View { environment(\.glassID, id.map { _ApxGlassName(id: AnyHashable($0), space: namespace) }) }
  /// Without a GlassEffectContainer around it every effect stays a shape of its own.
  nonisolated public func glassEffectUnion(id: (some Hashable & Sendable)?, namespace: Namespace.ID) -> some View { environment(\.glassUnion, id.map { _ApxGlassName(id: AnyHashable($0), space: namespace) }) }
  /// A view with glass comes and goes as any other: it fades. With `.identity` it is there at once, and with `.matchedGeometry` it comes out of the shape beside it.
  public func glassEffectTransition(_ transition: GlassEffectTransition) -> some View { modifier(_ApxGlassTransition(kind: transition._apx)) }

  nonisolated public func backgroundExtensionEffect() -> some View { modifier(_ApxExtension(isEnabled: true)) }
  nonisolated public func backgroundExtensionEffect(isEnabled: Bool) -> some View { modifier(_ApxExtension(isEnabled: isEnabled)) }
}
private struct _ApxGlassTransition: ViewModifier {
  let kind: _ApxToken
  @Environment(\.glassField) private var field
  func body(content: Content) -> some View {
    switch kind {
    case GlassEffectTransition.identity._apx: content.transition(.identity)
    case GlassEffectTransition.matchedGeometry._apx: content.transition(_ApxGlassEmerging(field: field))
    default: content
    }
  }
}
/// Out of the place and size of the nearest shape, and back into it.
private struct _ApxGlassEmerging: Transition {
  let field: _ApxGlassField?
  func body(content: Content, phase: TransitionPhase) -> some View {
    content.modifier(_ApxMotion(opacity: phase.isIdentity ? 1 : 0, away: phase.isIdentity ? 0 : 1, other: { [weak field] in field?.neighbor(of: $0) }))
  }
}

/// Mirrored and blurred pictures of a view where the safe area beside it ends. The view is there once: its state, its tasks and what appears in it.
private struct _ApxExtension: ViewModifier {
  let isEnabled: Bool
  @Environment(\.layoutDirection) private var direction
  func body(content: Content) -> some View {
    content.modifier(_ApxEchoed()).background { if isEnabled { GeometryReader { g in
      let i = g.safeAreaInsets, rtl = direction == .rightToLeft
      _ApxEchoes(room: UIEdgeInsets(top: i.top, left: rtl ? i.trailing : i.leading, bottom: i.bottom, right: rtl ? i.leading : i.trailing)).accessibilityHidden(true)
    } } }
  }
}
/// Around the view alone: what the pictures show.
private struct _ApxEchoed: ViewModifier {
  typealias Body = Never
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEffect.make(m, c, old, cx) { _, _ in } }
}
private struct _ApxEchoes: View {
  typealias Body = Never
  let room: UIEdgeInsets
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxEchoNode ?? _ApxEchoNode(cx)
    n.context = cx
    if n.room != v.room { n.room = v.room; n.show() }
    return n
  }
}
private final class _ApxEchoNode: _ApxLeaf<_ApxEchoView> {
  var room = UIEdgeInsets.zero
  init(_ cx: _ApxContext) { super.init(_ApxEchoView(), cx) }
  override func measure(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions(by: .zero) }
  override func arrange(_ r: CGRect) { super.arrange(r); show() }
  func show() {
    var n = above
    while let x = n, !(x is _ApxLayerWrapper) { n = x.above }
    guard let size = frame?.size, let source = (n as? _ApxLayerWrapper)?.inside.view else { return }
    ui.show(source.layer, size, room)
  }
}
@_silgen_name("ApxCAEchoOf") private func echo(_ echo: CALayer, of: CALayer, _ room: UIEdgeInsets)
private final class _ApxEchoView: UIView {
  private let pictures = (NSClassFromString("ApxEchoLayer") as! CALayer.Type).init()
  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    layer.addSublayer(pictures)
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  func show(_ source: CALayer, _ size: CGSize, _ room: UIEdgeInsets) {
    CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
    pictures.frame = CGRect(origin: .zero, size: size)
    echo(pictures, of: source, room)
  }
}
#endif

// ArrangementView: two views beside each other or one over the other. There is no display here that folds, so that both styles always have a flat one.
#if canImport(UIKit)
import CoreGraphics
import Foundation

public struct ArrangementViewStyleConfiguration {
  public struct Primary: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Secondary: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let primary: Primary
  public let secondary: Secondary
}
@MainActor @preconcurrency public protocol ArrangementViewStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Configuration) -> Body
  typealias Configuration = ArrangementViewStyleConfiguration
}
public struct ArrangementView<Primary: View, Secondary: View>: View {
  var primary: Primary, secondary: Secondary
  nonisolated public init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) { self.primary = primary(); self.secondary = secondary() }
  public var body: some View {
    _ApxStyledControl(ArrangementViewStyleConfiguration(primary: .init(_apx: AnyView(primary)), secondary: .init(_apx: AnyView(secondary)))) { AnyView(AutomaticArrangementViewStyle().makeBody(configuration: $0)) }
  }
}
extension ArrangementView where Primary == ArrangementViewStyleConfiguration.Primary, Secondary == ArrangementViewStyleConfiguration.Secondary {
  /// For a style that changes another one.
  nonisolated public init(_ configuration: ArrangementViewStyleConfiguration) { primary = configuration.primary; secondary = configuration.secondary }
}
/// As documented, the one that splits.
public struct AutomaticArrangementViewStyle: ArrangementViewStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { SplitArrangementViewStyle().makeBody(configuration: configuration) }
}
public struct SplitArrangementViewStyle: ArrangementViewStyle {
  var axes: Axis.Set = [.horizontal, .vertical]
  nonisolated public init() {}
  nonisolated public func axes(_ axes: Axis.Set) -> SplitArrangementViewStyle { var s = self; s.axes = axes; return s }
  public func makeBody(configuration c: Configuration) -> some View {
    _ApxAlong(axes: axes) { axis, both in _ApxSplitLayout(axis: axis) { c.primary; if both { c.secondary } } }
  }
}
public struct OverlayArrangementViewStyle: ArrangementViewStyle {
  var axes: Axis.Set = [.horizontal, .vertical]
  nonisolated public init() {}
  nonisolated public func axes(_ axes: Axis.Set) -> OverlayArrangementViewStyle { var s = self; s.axes = axes; return s }
  public func makeBody(configuration c: Configuration) -> some View {
    _ApxAlong(axes: axes) { _, both in ZStack { if both { c.secondary }; c.primary }.frame(maxWidth: .infinity, maxHeight: .infinity) }
  }
}
extension ArrangementViewStyle where Self == AutomaticArrangementViewStyle { nonisolated public static var automatic: AutomaticArrangementViewStyle { .init() } }
extension ArrangementViewStyle where Self == SplitArrangementViewStyle { nonisolated public static var split: SplitArrangementViewStyle { .init() } }
extension ArrangementViewStyle where Self == OverlayArrangementViewStyle { nonisolated public static var overlay: OverlayArrangementViewStyle { .init() } }

/// Along which axis the room is longer, and whether the style has it: else only the primary view is shown. UNDOCUMENTED: that a square one is upright.
private struct _ApxAlong<V: View>: View {
  let axes: Axis.Set, content: (Axis, Bool) -> V
  init(axes: Axis.Set, @ViewBuilder content: @escaping (Axis, Bool) -> V) { self.axes = axes; self.content = content }
  var body: some View {
    GeometryReader { g in let axis = g.size.width > g.size.height ? Axis.horizontal : .vertical; content(axis, axes.contains(axis == .horizontal ? .horizontal : .vertical)) }
  }
}
private enum _ApxSplitRatio: LayoutValueKey { static var defaultValue: CGFloat? { nil } }
private enum _ApxSplitFixed: LayoutValueKey { static var defaultValue: Axis.Set { [] } }
/// Both halves, or as the views say. The view with the higher priority, or else the first, has its size before the other.
private struct _ApxSplitLayout: Layout {
  let axis: Axis
  private func parts(_ z: CGSize, _ s: Subviews) -> [CGFloat] {
    let all = axis == .horizontal ? z.width : z.height
    if s.count < 2 { return [all] }
    let want: [CGFloat?] = s.map { v in
      if v[_ApxSplitFixed.self].contains(axis == .horizontal ? .horizontal : .vertical) {
        let own = v.sizeThatFits(axis == .horizontal ? ProposedViewSize(width: nil, height: z.height) : ProposedViewSize(width: z.width, height: nil))
        return min(all, axis == .horizontal ? own.width : own.height)
      }
      return v[_ApxSplitRatio.self].map { max(0, min(1, $0)) * all }
    }
    let first = s[1].priority > s[0].priority ? 1 : 0, other = 1 - first
    var r: [CGFloat] = [all / 2, all / 2]
    switch (want[first], want[other]) {
    case (nil, nil): break
    case (let a?, nil): r[first] = a; r[other] = all - a
    case (nil, let b?): r[other] = b; r[first] = all - b
    // What both together do not fill goes to the first.
    case (let a?, let b?): r[other] = min(b, all - a); r[first] = all - r[other]
    }
    return r
  }
  func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { p.replacingUnspecifiedDimensions(by: .zero) }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    var at = b.origin
    for (v, l) in zip(s, parts(b.size, s)) {
      let z = axis == .horizontal ? CGSize(width: l, height: b.height) : CGSize(width: b.width, height: l)
      v.place(at: CGPoint(x: at.x + z.width / 2, y: at.y + z.height / 2), anchor: .center, proposal: ProposedViewSize(z))
      if axis == .horizontal { at.x += l } else { at.y += l }
    }
  }
}
extension View {
  nonisolated public func arrangementViewStyle<S: ArrangementViewStyle>(_ style: S) -> some View {
    modifier(_ApxStyleModifier<S, ArrangementViewStyleConfiguration>(style: style) { s, c in MainActor.assumeIsolated { AnyView(s.makeBody(configuration: c)) } })
  }
  nonisolated public func splitArrangementFixedLayoutSize(horizontal: Bool = true, vertical: Bool = true) -> some View {
    layoutValue(key: _ApxSplitFixed.self, value: (horizontal ? Axis.Set.horizontal : []).union(vertical ? .vertical : []))
  }
  nonisolated public func splitArrangementLayoutRatio(_ ratio: CGFloat?) -> some View { layoutValue(key: _ApxSplitRatio.self, value: ratio) }
}
#endif

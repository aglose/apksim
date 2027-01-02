// What else a view tells an assistive technology: the data of a chart, details, and that it stands for another control. The kit and the module
// Accessibility have the values; what asks for them here is a test.
#if canImport(UIKit)
import Accessibility
import CoreGraphics
import Foundation
import UIKit

extension View {
  /// Sets something on the view that speaks for this one, again with each change.
  nonisolated func _apxSaying(_ f: @escaping (_ApxNode, _ApxSaysView) -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    var m = AccessibilityAttachmentModifier()
    m.extra = [f]
    return ModifiedContent(content: self, modifier: m)
  }
}

// MARK: Charts

public protocol AXChartDescriptorRepresentable {
  func makeChartDescriptor() -> AXChartDescriptor
  func updateChartDescriptor(_ descriptor: AXChartDescriptor)
}
extension AXChartDescriptorRepresentable { public func updateChartDescriptor(_ descriptor: AXChartDescriptor) {} }
extension _ApxSaysView: AXChart {
  var accessibilityChartDescriptor: AXChartDescriptor? { get { chart as? AXChartDescriptor } set { chart = newValue } }
}
extension View {
  /// One descriptor for as long as the view is there, which the app brings up to date.
  nonisolated public func accessibilityChartDescriptor<R: AXChartDescriptorRepresentable>(_ representable: R) -> some View {
    _apxSaying { _, v in
      let c = v.accessibilityChartDescriptor ?? representable.makeChartDescriptor()
      representable.updateChartDescriptor(c); v.accessibilityChartDescriptor = c
    }
  }
}

// MARK: Details

extension _ApxSaysView: AXCustomContentProvider {
  /// Those of the modifiers inside, then its own: each of them has one.
  private var all: [(key: String, content: AnyObject?)] {
    var r = subviews.count == 1 ? (subviews[0] as? _ApxSaysView)?.all ?? [] : []
    for d in details { if let i = r.firstIndex(where: { $0.key == d.key }) { if d.content == nil { r.remove(at: i) } else { r[i] = d } } else if d.content != nil { r.append(d) } }
    return r
  }
  var accessibilityCustomContent: [AXCustomContent]? {
    get { let a = all.compactMap { $0.content as? AXCustomContent }; return a.isEmpty ? nil : a }
    set { details = (newValue ?? []).map { ($0.label, $0) } }
  }
}
extension View {
  /// Documented: a value for a key that is there already takes its place, and nil takes it away. The outer modifier is the later one.
  nonisolated private func _apxDetail(_ key: String?, _ label: Text, _ value: Text?, _ importance: AXCustomContent.Importance) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
    _apxSaying { n, v in
      let e = n.context.environment, l = label.string(e), c = value.map { AXCustomContent(label: l, value: $0.string(e)) }
      c?.importance = importance
      v.details = [(key ?? l, c)]
    }
  }
  nonisolated public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ value: Text?, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(key.id, key.label, value, importance) }
  nonisolated public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ valueKey: LocalizedStringKey, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(key.id, key.label, Text(valueKey), importance) }
  @_disfavoredOverload nonisolated public func accessibilityCustomContent<V: StringProtocol>(_ key: AccessibilityCustomContentKey, _ value: V, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(key.id, key.label, Text(value), importance) }
  nonisolated public func accessibilityCustomContent(_ label: Text, _ value: Text, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(nil, label, value, importance) }
  nonisolated public func accessibilityCustomContent(_ labelKey: LocalizedStringKey, _ value: Text, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(nil, Text(labelKey), value, importance) }
  nonisolated public func accessibilityCustomContent(_ labelKey: LocalizedStringKey, _ valueKey: LocalizedStringKey, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(nil, Text(labelKey), Text(valueKey), importance) }
  @_disfavoredOverload nonisolated public func accessibilityCustomContent<V: StringProtocol>(_ labelKey: LocalizedStringKey, _ value: V, importance: AXCustomContent.Importance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { _apxDetail(nil, Text(labelKey), Text(value), importance) }
}

// MARK: Another view in its place

/// Around the views of a representation, which nobody sees.
final class _ApxStandInView: _ApxBox {}
private final class _ApxStandInWrapper: _ApxWrapper { let ui = _ApxStandInView(); override var view: _ApxView? { ui } }
private struct _ApxStandIn: ViewModifier {
  typealias Body = Never
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEachNode<Self, _ApxStandInWrapper>.make(m, c, old, cx, new: { _ApxStandInWrapper($0, $1) }, tune: { _, _ in }) }
}
extension View {
  /// UNDOCUMENTED here: one element, with what the first control of the representation is and all its texts, whatever that has beside it.
  nonisolated public func accessibilityRepresentation<V: View>(@ViewBuilder representation: () -> V) -> some View {
    let v = representation()
    var m = AccessibilityAttachmentModifier()
    m.children = .ignore; m.isRepresented = true
    return background { v.modifier(_ApxStandIn()).opacity(0).allowsHitTesting(false) }.modifier(m)
  }
  /// The elements of the other views, laid out in the frame of this one, stand in its place. UNDOCUMENTED here: what the view itself has is still in the tree.
  nonisolated public func accessibilityChildren<V: View>(@ViewBuilder children: () -> V) -> some View {
    let v = children()
    var m = AccessibilityAttachmentModifier()
    m.children = .contain; m.hasOthers = true
    return background { v.modifier(_ApxStandIn()).opacity(0).allowsHitTesting(false) }.modifier(m)
  }
}
/// A view that nobody sees, as an element where it stands.
private final class _ApxOtherElement: UIAccessibilityElement {
  let view: UIView
  init(_ v: UIView, in c: UIView) { view = v; super.init(accessibilityContainer: c) }
  override var accessibilityLabel: String? { get { view.accessibilityLabel ?? (view as? UILabel)?.text } set {} }
  override var accessibilityValue: String? { get { view.accessibilityValue } set {} }
  override var accessibilityHint: String? { get { view.accessibilityHint } set {} }
  override var accessibilityIdentifier: String? { get { view.accessibilityIdentifier } set {} }
  override var accessibilityTraits: UIAccessibilityTraits { get { view.accessibilityTraits } set {} }
  override var accessibilityFrame: CGRect { get { UIAccessibility.convertToScreenCoordinates(view.bounds, in: view) } set {} }
  override func accessibilityActivate() -> Bool { view.accessibilityActivate() }
}
func _apxElements(_ stand: UIView) -> [Any] {
  func find(_ v: UIView) -> [UIView] {
    if v.isHidden || v.accessibilityElementsHidden { return [] }
    return v.isAccessibilityElement || v is UILabel || v is UIControl ? [v] : v.subviews.flatMap(find)
  }
  return find(stand).map { _ApxOtherElement($0, in: stand) }
}
#endif

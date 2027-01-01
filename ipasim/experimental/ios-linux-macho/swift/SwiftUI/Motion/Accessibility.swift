// What a view says of itself to those who do not see it, given to the kit's accessibility: the runner's `nodes` and `tap-text` read it there.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct AccessibilityTraits: SetAlgebra, Sendable {
  var bits: UInt64 = 0
  public init() {}
  init(_ b: UInt64) { bits = b }
  init(_ t: UIAccessibilityTraits) { bits = t.rawValue }
  public static let isButton = AccessibilityTraits(.button), isHeader = AccessibilityTraits(.header), isSelected = AccessibilityTraits(.selected), isLink = AccessibilityTraits(.link)
  public static let isSearchField = AccessibilityTraits(.searchField), isImage = AccessibilityTraits(.image), playsSound = AccessibilityTraits(.playsSound)
  public static let isKeyboardKey = AccessibilityTraits(.keyboardKey), isStaticText = AccessibilityTraits(.staticText), isSummaryElement = AccessibilityTraits(.summaryElement)
  public static let updatesFrequently = AccessibilityTraits(.updatesFrequently), startsMediaSession = AccessibilityTraits(.startsMediaSession)
  public static let allowsDirectInteraction = AccessibilityTraits(.allowsDirectInteraction), causesPageTurn = AccessibilityTraits(.causesPageTurn), isTabBar = AccessibilityTraits(.tabBar)
  /// Those that the kit has no trait for.
  public static let isModal = AccessibilityTraits(1 << 62), isToggle = AccessibilityTraits(1 << 61)
  static let own: UInt64 = 3 << 61
  public init(arrayLiteral e: AccessibilityTraits...) { bits = e.reduce(0) { $0 | $1.bits } }
  public func contains(_ m: AccessibilityTraits) -> Bool { bits & m.bits == m.bits }
  public func union(_ o: AccessibilityTraits) -> AccessibilityTraits { .init(bits | o.bits) }
  public func intersection(_ o: AccessibilityTraits) -> AccessibilityTraits { .init(bits & o.bits) }
  public func symmetricDifference(_ o: AccessibilityTraits) -> AccessibilityTraits { .init(bits ^ o.bits) }
  @discardableResult public mutating func insert(_ m: AccessibilityTraits) -> (inserted: Bool, memberAfterInsert: AccessibilityTraits) { let had = contains(m); bits |= m.bits; return (!had, m) }
  @discardableResult public mutating func remove(_ m: AccessibilityTraits) -> AccessibilityTraits? { let r = bits & m.bits; bits &= ~m.bits; return r == 0 ? nil : .init(r) }
  @discardableResult public mutating func update(with m: AccessibilityTraits) -> AccessibilityTraits? { let r = bits & m.bits; bits |= m.bits; return r == 0 ? nil : .init(r) }
  public mutating func formUnion(_ o: AccessibilityTraits) { bits |= o.bits }
  public mutating func formIntersection(_ o: AccessibilityTraits) { bits &= o.bits }
  public mutating func formSymmetricDifference(_ o: AccessibilityTraits) { bits ^= o.bits }
}
public struct AccessibilityActionKind: Equatable, Sendable {
  enum Kind: Equatable, Sendable { case activate, escape, magicTap, delete, named(String) }
  let kind: Kind, name: Text?
  init(_ k: Kind, _ n: Text? = nil) { kind = k; name = n }
  public static let `default` = AccessibilityActionKind(.activate), escape = AccessibilityActionKind(.escape), magicTap = AccessibilityActionKind(.magicTap), delete = AccessibilityActionKind(.delete)
  public init(named name: Text) { self.init(.named(name.string(EnvironmentValues())), name) }
}
public struct AccessibilityChildBehavior: Hashable, Sendable {
  let n: Int
  public static let ignore = AccessibilityChildBehavior(n: 0), combine = AccessibilityChildBehavior(n: 1), contain = AccessibilityChildBehavior(n: 2)
}
public enum AccessibilityAdjustmentDirection: Hashable, Sendable { case increment, decrement }

/// One for all that is said in a row: `label("a").accessibilityValue("b")` adds to the modifier that is there. What is said last counts.
public struct AccessibilityAttachmentModifier: ViewModifier {
  public typealias Body = Never
  var label: Text?, value: Text?, hint: Text?, identifier: String?, isHidden: Bool?, adds = AccessibilityTraits(), removes = AccessibilityTraits()
  var actions: [(kind: AccessibilityActionKind, run: () -> Void)] = [], adjust: ((AccessibilityAdjustmentDirection) -> Void)?
  var inputs: [Text]?, children: AccessibilityChildBehavior?, more: [(_ApxNode) -> [_ApxAction]] = []
  /// AccessibilityMore.swift and Rotors.swift: what they set on the view, and that it speaks for the control in it that nobody sees.
  var extra: [(_ApxNode, _ApxSaysView) -> Void] = [], isRepresented = false, hasOthers = false
  /// AccessibilityReader.swift: what only a reader's cursor asks for.
  var priority: Double?, point: _ApxActivation?, scroll: ((Edge) -> Void)?, zoom: ((AccessibilityZoomGestureAction) -> Void)?, context: AccessibilityTextContentType?
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxSaysWrapper>.make(m, c, old, cx, new: { _ApxSaysWrapper($0, $1) }, tune: { w, m in w.ui.say(m, w) })
  }
}
final class _ApxSaysWrapper: _ApxWrapper {
  let ui = _ApxSaysView()
  override var view: _ApxView? { ui }
}
final class _ApxSaysView: _ApxBox {
  private var m = AccessibilityAttachmentModifier(), says: (label: String?, value: String?, hint: String?) = (nil, nil, nil), turns = false
  /// AccessibilityReader.swift.
  var links: [_ApxReaderLinkBase] = [], pairs: [_ApxPairPlace] = []
  var chart: AnyObject?, details: [(key: String, content: AnyObject?)] = []
  override func didMoveToWindow() { super.didMoveToWindow(); for l in links { l.moved() } }
  func say(_ n: AccessibilityAttachmentModifier, _ w: _ApxNode) {
    let e = w.context.environment
    m = n
    says = (n.label?.string(e), n.value?.string(e), n.hint?.string(e))
    accessibilityIdentifier = n.identifier
    accessibilityElementsHidden = n.isHidden ?? false
    accessibilityViewIsModal = n.adds.contains(.isModal)
    if let i = n.inputs { accessibilityUserInputLabels = i.map { $0.string(e) } }
    accessibilityCustomActions = n.actions.compactMap { a in
      guard let t = a.kind.name else { return nil }
      return UIAccessibilityCustomAction(name: t.string(e)) { _ in a.run(); return true }
    } + n.more.flatMap { $0(w) }.map { a in UIAccessibilityCustomAction(name: a.title) { _ in a.run(); return true } }
    turns = e.layoutDirection == .rightToLeft
    accessibilityTextualContext = n.context?.kit
    for p in pairs { p.leave(self) }
    pairs = []; let were = links; links = []
    if !n.extra.isEmpty { accessibilityCustomRotors = nil; for f in n.extra { f(w, self) } }
    for l in were where !links.contains(where: { $0 === l }) { l.view = nil }
  }
  /// The one view in it that is an element by itself, a control or a text: what it is, this is too.
  private var content: UIView? {
    if m.isRepresented { return standIn.flatMap { control($0) ?? $0 } }
    var v: UIView = self
    while v.subviews.count == 1, let s = v.subviews.first { v = s; if !(v is _ApxBox) || v is _ApxSaysView { return v } }
    return nil
  }
  private var standIn: UIView? { func find(_ v: UIView) -> UIView? { v is _ApxStandInView ? v : v.subviews.lazy.compactMap(find).first }; return find(self) }
  private func control(_ v: UIView) -> UIView? { v is UIControl || (v as? _ApxSaysView)?.isAccessibilityElement ?? false ? v : v.subviews.lazy.compactMap { self.control($0) }.first }
  private func texts(_ v: UIView) -> [String] {
    if v.isHidden || v.accessibilityElementsHidden { return [] }
    if let s = v.accessibilityLabel, !s.isEmpty { return [s] }
    if let l = v as? UILabel { return (l.text ?? "").isEmpty ? [] : [l.text!] }
    return v.subviews.flatMap(texts)
  }
  private func isKind(_ k: AccessibilityActionKind) -> Bool { m.actions.contains { $0.kind == k } }
  private func run(_ k: AccessibilityActionKind) -> Bool { let a = m.actions.last { $0.kind == k }; a?.run(); return a != nil }

  override var isAccessibilityElement: Bool {
    get { m.isHidden != true && m.children != .contain && (m.children != nil || says.label != nil || says.value != nil || !m.adds.isEmpty || !m.actions.isEmpty || isOne) }
    set {}
  }
  /// What a reader does with the view makes it an element only when there is one thing in it: a stack's children stay as they are.
  private var isOne: Bool { (m.point != nil || m.zoom != nil || pairedLabel != nil) && content != nil }
  private var pairedLabel: String? { pairs.last { !$0.isLabel }?.other.map { texts($0).joined(separator: ", ") } }
  private var words: String? { content.map { texts($0).joined(separator: ", ") } }
  @objc(_apxAccessibilityPriority) var readingPriority: NSNumber? { m.priority.map { NSNumber(value: $0) } }
  @objc(_apxAccessibilityContains) var ordersItsOwn: Bool { m.children == .contain }
  override var accessibilityActivationPoint: CGPoint {
    get {
      switch m.point {
      case .unit(let p): let x = turns ? 1 - p.x : p.x; return UIAccessibility.convertToScreenCoordinates(CGRect(x: bounds.minX + bounds.width * x, y: bounds.minY + bounds.height * p.y, width: 0, height: 0), in: self).origin
      case .at(let p): return UIAccessibility.convertToScreenCoordinates(CGRect(origin: p, size: .zero), in: self).origin
      case nil: return content?.accessibilityActivationPoint ?? super.accessibilityActivationPoint
      }
    }
    set {}
  }
  override func accessibilityScroll(_ d: UIAccessibilityScrollDirection) -> Bool {
    guard let f = m.scroll else { return false }
    switch d {
    case .up, .previous: f(.top)
    case .down, .next: f(.bottom)
    case .left: f(turns ? .trailing : .leading)
    case .right: f(turns ? .leading : .trailing)
    @unknown default: return false
    }
    return true
  }
  private func zoom(_ d: AccessibilityZoomGestureAction.Direction, _ p: CGPoint) -> Bool {
    guard let f = m.zoom else { return false }
    let o = UIAccessibility.convertToScreenCoordinates(bounds, in: self), at = CGPoint(x: p.x - o.minX, y: p.y - o.minY)
    f(AccessibilityZoomGestureAction(direction: d, location: UnitPoint(x: o.width > 0 ? at.x / o.width : 0, y: o.height > 0 ? at.y / o.height : 0), point: at))
    return true
  }
  override func accessibilityZoomIn(at p: CGPoint) -> Bool { zoom(.zoomIn, p) }
  override func accessibilityZoomOut(at p: CGPoint) -> Bool { zoom(.zoomOut, p) }
  override var accessibilityLabel: String? {
    get { says.label ?? pairedLabel ?? (m.isRepresented ? standIn.map { texts($0).joined(separator: ", ") } : m.children == .combine ? subviews.flatMap(texts).joined(separator: ", ") : isAccessibilityElement ? content?.accessibilityLabel ?? (isOne ? words : nil) : nil) }
    set {}
  }
  override var accessibilityValue: String? { get { says.value ?? (m.isRepresented || isOne ? content?.accessibilityValue : nil) ?? (pairedLabel == nil ? nil : words) } set {} }
  override var accessibilityElements: [Any]? { get { m.hasOthers ? standIn.map(_apxElements) : super.accessibilityElements } set { super.accessibilityElements = newValue } }
  override var accessibilityHint: String? { get { says.hint } set {} }
  override var accessibilityTraits: UIAccessibilityTraits {
    get {
      var t = says.label != nil || says.value != nil || m.children != nil || !m.adds.isEmpty || isOne ? content?.accessibilityTraits.rawValue ?? 0 : 0
      if let c = content as? UIControl, c.isEnabled == false { t |= UIAccessibilityTraits.notEnabled.rawValue }
      t = (t | m.adds.bits) & ~m.removes.bits & ~AccessibilityTraits.own
      if m.adjust != nil { t |= UIAccessibilityTraits.adjustable.rawValue }
      if m.zoom != nil { t |= UIAccessibilityTraits.supportsZoom.rawValue }
      return UIAccessibilityTraits(rawValue: t)
    }
    set {}
  }
  override func accessibilityActivate() -> Bool { run(.default) || content?.accessibilityActivate() ?? false }
  override func accessibilityPerformEscape() -> Bool { run(.escape) }
  override func accessibilityPerformMagicTap() -> Bool { run(.magicTap) }
  override func accessibilityIncrement() { if let f = m.adjust { f(.increment) } else if m.isRepresented { content?.accessibilityIncrement() } }
  override func accessibilityDecrement() { if let f = m.adjust { f(.decrement) } else if m.isRepresented { content?.accessibilityDecrement() } }
}

private func also<C: View>(_ v: C, _ f: (inout AccessibilityAttachmentModifier) -> Void) -> ModifiedContent<C, AccessibilityAttachmentModifier> {
  var m = AccessibilityAttachmentModifier(); f(&m); return ModifiedContent(content: v, modifier: m)
}
private func also<C>(_ v: ModifiedContent<C, AccessibilityAttachmentModifier>, _ f: (inout AccessibilityAttachmentModifier) -> Void) -> ModifiedContent<C, AccessibilityAttachmentModifier> {
  var v = v; f(&v.modifier); return v
}
extension View {
  nonisolated public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.label = Text(labelKey) } }
  nonisolated public func accessibilityLabel(_ label: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.label = label } }
  @_disfavoredOverload nonisolated public func accessibilityLabel<S: StringProtocol>(_ label: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.label = Text(label) } }
  nonisolated public func accessibilityValue(_ valueKey: LocalizedStringKey) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.value = Text(valueKey) } }
  nonisolated public func accessibilityValue(_ value: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.value = value } }
  @_disfavoredOverload nonisolated public func accessibilityValue<S: StringProtocol>(_ value: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.value = Text(value) } }
  nonisolated public func accessibilityHint(_ hintKey: LocalizedStringKey) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.hint = Text(hintKey) } }
  nonisolated public func accessibilityHint(_ hint: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.hint = hint } }
  @_disfavoredOverload nonisolated public func accessibilityHint<S: StringProtocol>(_ hint: S) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.hint = Text(hint) } }
  nonisolated public func accessibilityIdentifier(_ identifier: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.identifier = identifier } }
  nonisolated public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { if isEnabled { $0.identifier = identifier } } }
  nonisolated public func accessibilityHidden(_ hidden: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.isHidden = hidden } }
  nonisolated public func accessibilityHidden(_ hidden: Bool, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { if isEnabled { $0.isHidden = hidden } } }
  nonisolated public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(traits); $0.removes.remove(traits) } }
  nonisolated public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.removes.formUnion(traits); $0.adds.remove(traits) } }
  nonisolated public func accessibilityAction(_ actionKind: AccessibilityActionKind = .default, _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((actionKind, handler)) } }
  nonisolated public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: name), handler)) } }
  nonisolated public func accessibilityAction(named nameKey: LocalizedStringKey, _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: Text(nameKey)), handler)) } }
  @_disfavoredOverload nonisolated public func accessibilityAction<S: StringProtocol>(named name: S, _ handler: @escaping () -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: Text(name)), handler)) } }
  nonisolated public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.adjust = handler } }
  nonisolated public func accessibilitySortPriority(_ sortPriority: Double) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.priority = sortPriority } }
  nonisolated public func accessibilityInputLabels(_ inputLabelKeys: [LocalizedStringKey]) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabelKeys.map { Text($0) } } }
  nonisolated public func accessibilityInputLabels(_ inputLabels: [Text]) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabels } }
  @_disfavoredOverload nonisolated public func accessibilityInputLabels<S: StringProtocol>(_ inputLabels: [S]) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabels.map { Text($0) } } }
  nonisolated public func accessibilityHeading(_ level: AccessibilityHeadingLevel) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(.isHeader) } }
  nonisolated public func accessibilityActivationPoint(_ activationPoint: UnitPoint) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.point = .unit(activationPoint) } }
  nonisolated public func accessibilityActivationPoint(_ activationPoint: CGPoint) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.point = .at(activationPoint) } }
  nonisolated public func accessibilityScrollAction(_ handler: @escaping (Edge) -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.scroll = handler } }
  nonisolated public func accessibilityZoomAction(_ handler: @escaping (AccessibilityZoomGestureAction) -> Void) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.zoom = handler } }
  nonisolated public func accessibilityTextContentType(_ value: AccessibilityTextContentType) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.context = value } }
  nonisolated public func accessibility(label: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.label = label } }
  nonisolated public func accessibility(value: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.value = value } }
  nonisolated public func accessibility(hint: Text) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.hint = hint } }
  nonisolated public func accessibility(identifier: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.identifier = identifier } }
  nonisolated public func accessibility(hidden: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.isHidden = hidden } }
  nonisolated public func accessibility(addTraits traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(traits); $0.removes.remove(traits) } }
  nonisolated public func accessibility(removeTraits traits: AccessibilityTraits) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { also(self) { $0.removes.formUnion(traits); $0.adds.remove(traits) } }
}
extension ModifiedContent where Modifier == AccessibilityAttachmentModifier {
  nonisolated public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.label = Text(labelKey) } }
  nonisolated public func accessibilityLabel(_ label: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.label = label } }
  @_disfavoredOverload nonisolated public func accessibilityLabel<S: StringProtocol>(_ label: S) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.label = Text(label) } }
  nonisolated public func accessibilityValue(_ valueKey: LocalizedStringKey) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.value = Text(valueKey) } }
  nonisolated public func accessibilityValue(_ value: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.value = value } }
  @_disfavoredOverload nonisolated public func accessibilityValue<S: StringProtocol>(_ value: S) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.value = Text(value) } }
  nonisolated public func accessibilityHint(_ hintKey: LocalizedStringKey) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.hint = Text(hintKey) } }
  nonisolated public func accessibilityHint(_ hint: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.hint = hint } }
  @_disfavoredOverload nonisolated public func accessibilityHint<S: StringProtocol>(_ hint: S) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.hint = Text(hint) } }
  nonisolated public func accessibilityIdentifier(_ identifier: String) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.identifier = identifier } }
  nonisolated public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { if isEnabled { $0.identifier = identifier } } }
  nonisolated public func accessibilityHidden(_ hidden: Bool) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.isHidden = hidden } }
  nonisolated public func accessibilityHidden(_ hidden: Bool, isEnabled: Bool) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { if isEnabled { $0.isHidden = hidden } } }
  nonisolated public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(traits); $0.removes.remove(traits) } }
  nonisolated public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.removes.formUnion(traits); $0.adds.remove(traits) } }
  nonisolated public func accessibilityAction(_ actionKind: AccessibilityActionKind = .default, _ handler: @escaping () -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((actionKind, handler)) } }
  nonisolated public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: name), handler)) } }
  nonisolated public func accessibilityAction(named nameKey: LocalizedStringKey, _ handler: @escaping () -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: Text(nameKey)), handler)) } }
  @_disfavoredOverload nonisolated public func accessibilityAction<S: StringProtocol>(named name: S, _ handler: @escaping () -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.actions.append((AccessibilityActionKind(named: Text(name)), handler)) } }
  nonisolated public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.adjust = handler } }
  nonisolated public func accessibilitySortPriority(_ sortPriority: Double) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.priority = sortPriority } }
  nonisolated public func accessibilityInputLabels(_ inputLabelKeys: [LocalizedStringKey]) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabelKeys.map { Text($0) } } }
  nonisolated public func accessibilityInputLabels(_ inputLabels: [Text]) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabels } }
  @_disfavoredOverload nonisolated public func accessibilityInputLabels<S: StringProtocol>(_ inputLabels: [S]) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.inputs = inputLabels.map { Text($0) } } }
  nonisolated public func accessibilityHeading(_ level: AccessibilityHeadingLevel) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(.isHeader) } }
  nonisolated public func accessibilityActivationPoint(_ activationPoint: UnitPoint) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.point = .unit(activationPoint) } }
  nonisolated public func accessibilityActivationPoint(_ activationPoint: CGPoint) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.point = .at(activationPoint) } }
  nonisolated public func accessibilityScrollAction(_ handler: @escaping (Edge) -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.scroll = handler } }
  nonisolated public func accessibilityZoomAction(_ handler: @escaping (AccessibilityZoomGestureAction) -> Void) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.zoom = handler } }
  nonisolated public func accessibilityTextContentType(_ value: AccessibilityTextContentType) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.context = value } }
  nonisolated public func accessibility(label: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.label = label } }
  nonisolated public func accessibility(value: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.value = value } }
  nonisolated public func accessibility(hint: Text) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.hint = hint } }
  nonisolated public func accessibility(identifier: String) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.identifier = identifier } }
  nonisolated public func accessibility(hidden: Bool) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.isHidden = hidden } }
  nonisolated public func accessibility(addTraits traits: AccessibilityTraits) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.adds.formUnion(traits); $0.removes.remove(traits) } }
  nonisolated public func accessibility(removeTraits traits: AccessibilityTraits) -> ModifiedContent<Content, AccessibilityAttachmentModifier> { also(self) { $0.removes.formUnion(traits); $0.adds.remove(traits) } }
}
extension View {
  /// The buttons in the content, as actions with a name.
  nonisolated public func accessibilityActions<C: View>(@ViewBuilder _ content: () -> C) -> some View { let c = content(); return also(self) { $0.more.append { _ApxMenuTree.actions(_ApxMenuTree(c, $0)) } } }
  nonisolated public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { also(self) { $0.children = children } }
  /// UNDOCUMENTED: the children in one element. Their elements are still there for a reader of the tree.
  nonisolated public func accessibilityElement<V: View>(@ViewBuilder children: () -> V) -> some View { accessibilityChildren(children: children) }
  /// Only for the sizes of text that begin with `accessibility1`, which no user of this machine has set.
  nonisolated public func accessibilityShowsLargeContentViewer() -> some View { self }
  nonisolated public func accessibilityShowsLargeContentViewer<V: View>(@ViewBuilder _ largeContentView: () -> V) -> some View { self }
  /// For a pointer that rests on the view, and as a hint for those who do not see it.
  nonisolated public func help(_ textKey: LocalizedStringKey) -> some View { accessibilityHint(Text(textKey)) }
  nonisolated public func help(_ text: Text) -> some View { accessibilityHint(text) }
  @_disfavoredOverload nonisolated public func help<S: StringProtocol>(_ text: S) -> some View { accessibilityHint(Text(text)) }
}
#endif

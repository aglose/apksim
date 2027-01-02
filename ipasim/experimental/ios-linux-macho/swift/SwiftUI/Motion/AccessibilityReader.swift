// What a reader with a cursor asks for: which view it is on, where it taps, how it zooms, and which text names which view. The cursor is the
// kit's (`frameworks/UIKit/core/VoiceOver.m`); the runner's command `voiceover` moves it.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

enum _ApxActivation { case unit(UnitPoint), at(CGPoint) }

public struct AccessibilityZoomGestureAction {
  @frozen public enum Direction: Hashable, Sendable { case zoomIn, zoomOut }
  public let direction: Direction, location: UnitPoint, point: CGPoint
}
extension AccessibilityTextContentType {
  /// The kit has no word for plain text.
  var kit: UIAccessibilityTextualContext? {
    switch n {
    case 1: return .console
    case 2: return .fileSystem
    case 3: return .messaging
    case 4: return .narrative
    case 5: return .sourceCode
    case 6: return .spreadsheet
    case 7: return .wordProcessing
    default: return nil
    }
  }
}

// MARK: The view that has the cursor

/// Its size depends on a type that is not frozen, but an app from Xcode knows its fields and copies them one by one: CheckReader shows that, whose
/// own code does so. Which values the first and the second are nothing shows.
@frozen @propertyWrapper public struct AccessibilityFocusState<Value: Hashable>: DynamicProperty {   // LAYOUT: probed
  @propertyWrapper @frozen public struct Binding {                               // LAYOUT: probed
    @usableFromInline var _binding: SwiftUI.Binding<Value>
    public var wrappedValue: Value { get { _binding.wrappedValue } nonmutating set { _binding.wrappedValue = newValue } }
    public var projectedValue: AccessibilityFocusState<Value>.Binding { self }
  }
  @usableFromInline var _technologies: AccessibilityTechnologies?
  @usableFromInline var _value: Value
  @usableFromInline var _location: _ApxLocation<Value>?
  @usableFromInline var _none: Value
  private init(_ v: Value, _ t: AccessibilityTechnologies?) { _technologies = t; _value = v; _none = v }
  public init() where Value == Bool { self.init(false, nil) }
  public init(for technologies: AccessibilityTechnologies) where Value == Bool { self.init(false, technologies) }
  public init<T: Hashable>() where Value == T? { self.init(nil, nil) }
  public init<T: Hashable>(for technologies: AccessibilityTechnologies) where Value == T? { self.init(nil, technologies) }
  public var wrappedValue: Value {
    get { _location?.get() ?? _value }
    nonmutating set { _location?.set(newValue, Transaction.current) }
  }
  public var projectedValue: AccessibilityFocusState<Value>.Binding { Binding(_binding: SwiftUI.Binding(location: _location ?? _ApxConstantLocation(_value), value: wrappedValue)) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxReaderBox<Value> ?? _ApxReaderBox(_value, _technologies, o)
    o.slots[slot] = b; _location = b
  }
}
/// A view and the value that says that the cursor is there.
class _ApxReaderLinkBase {
  weak var view: _ApxSaysView?
  /// The view came to a window or left it, and the cursor with it.
  func moved() {}
}
final class _ApxReaderLink<V: Hashable>: _ApxReaderLinkBase {
  var value: V
  weak var box: _ApxReaderBox<V>?
  init(_ v: V, _ b: _ApxReaderBox<V>) { value = v; box = b }
  /// The element that speaks for the view: an element around it has all that is in it.
  private var target: UIView? {
    guard let view else { return nil }
    var t: UIView = view, up = view.superview
    while let u = up { if u.isAccessibilityElement { t = u }; up = u.superview }
    return t
  }
  func has(_ e: Any?) -> Bool {
    guard let view, view.window != nil, let e else { return false }
    var at = e as AnyObject?
    while let o = at, !(o is UIView) { at = (o as? UIAccessibilityElement)?.accessibilityContainer as AnyObject? }
    guard let v = at as? UIView else { return false }
    return v === target || v.isDescendant(of: view)
  }
  override func moved() { box?.lookLater() }
  func ask() { if let t = target { UIAccessibility.post(notification: .layoutChanged, argument: t) } }
}
final class _ApxReaderBox<V: Hashable>: _ApxLocation<V> {
  private var value: V
  private let none: V, isListening: Bool
  private weak var owner: _ApxNode?
  private struct Weak { weak var link: _ApxReaderLink<V>? }
  private var links: [Weak] = [], watch: NSObjectProtocol?
  /// The app has said where the cursor goes, and it is not there yet.
  private var isMoving = false
  init(_ v: V, _ t: AccessibilityTechnologies?, _ o: _ApxNode) {
    value = v; none = v; owner = o; isListening = t?.contains(.voiceOver) ?? true
    super.init()
    if isListening {
      watch = NotificationCenter.default.addObserver(forName: UIAccessibility.elementFocusedNotification, object: nil, queue: nil) { [weak self] _ in self?.look() }
    }
  }
  deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }
  override func get() -> V { value }
  /// The view may come with the same change of the screen: so once that is right. When no reader runs, or no view has the value, the cursor is
  /// nowhere, and the state says so again.
  override func set(_ v: V, _ t: Transaction) {
    if value == v { return }
    let wasThere = value != none
    value = v; isMoving = true
    owner?.invalidate(t)
    owner?.after(.presentation) { [weak self] in
      guard let self, self.value == v else { return }
      if self.isListening, v != self.none { self.views.first { $0.value == v }?.ask() }
      // UNDOCUMENTED: `false` or nil does not take the cursor from where it is, as a reader is always somewhere.
      if v == self.none && wasThere { self.isMoving = false; return }
      DispatchQueue.main.async { self.isMoving = false; self.look() }  // after the cursor's own move, which waits too
    }
  }
  func lookLater() { DispatchQueue.main.async { [weak self] in self?.look() } }
  private var views: [_ApxReaderLink<V>] { links.compactMap(\.link).filter { $0.view?.window != nil } }
  private func look() {
    if isMoving { return }
    let e = isListening ? UIAccessibility.focusedElement(using: .notificationVoiceOver) : nil
    let new = views.first { $0.has(e) }?.value ?? none
    if new == value { return }
    value = new; owner?.invalidate(Transaction())
  }
  /// Whether nothing has the cursor, and nothing is about to.
  var isFree: Bool { value == none }
  func link(_ v: V, _ view: _ApxSaysView) -> _ApxReaderLinkBase {
    links.removeAll { $0.link == nil }
    let l = links.lazy.compactMap(\.link).first { $0.view === view && $0.value == v } ?? _ApxReaderLink(v, self)
    l.view = view
    if !links.contains(where: { $0.link === l }) { links.append(Weak(link: l)); if view.window != nil { lookLater() } }  // the cursor may be on it already
    return l
  }
}
extension View {
  nonisolated public func accessibilityFocused(_ condition: AccessibilityFocusState<Bool>.Binding) -> some View { accessibilityFocused(condition, equals: true) }
  nonisolated public func accessibilityFocused<V: Hashable>(_ binding: AccessibilityFocusState<V>.Binding, equals value: V) -> some View {
    _apxSaying { _, v in if let b = binding._binding.location as? _ApxReaderBox<V> { v.links.append(b.link(value, v)) } }
  }
}
/// Where the cursor goes when the view comes, unless the app has put it elsewhere.
struct _ApxReaderDefault<V: Hashable>: ViewModifier {
  let binding: AccessibilityFocusState<V>.Binding, value: V
  @State private var isDone = false
  func body(content: Content) -> some View {
    content.onAppear {
      if isDone { return }
      isDone = true
      if UIAccessibility.isVoiceOverRunning, (binding._binding.location as? _ApxReaderBox<V>)?.isFree ?? true { binding.wrappedValue = value }
    }
  }
}

// MARK: A text that names another view

/// Both places of a name, as weak as the views are.
private final class _ApxNamedPair { weak var label: _ApxSaysView?; weak var content: _ApxSaysView? }
struct _ApxPairPlace {
  private struct Name: Hashable { let id: AnyHashable, namespace: Namespace.ID }
  nonisolated(unsafe) private static var all: [Name: _ApxNamedPair] = [:]
  let isLabel: Bool
  private let pair: _ApxNamedPair
  var other: UIView? { isLabel ? pair.content : pair.label }
  init(_ v: _ApxSaysView, _ role: AccessibilityLabeledPairRole, _ id: AnyHashable, _ n: Namespace.ID) {
    let name = Name(id: id, namespace: n)
    if Self.all[name] == nil { Self.all = Self.all.filter { $0.value.label != nil || $0.value.content != nil } }
    pair = Self.all[name] ?? _ApxNamedPair()
    Self.all[name] = pair
    isLabel = role == .label
    if isLabel { pair.label = v } else { pair.content = v }
  }
  /// The view has another name now, or none.
  func leave(_ v: _ApxSaysView) { if isLabel, pair.label === v { pair.label = nil } else if !isLabel, pair.content === v { pair.content = nil } }
}
extension View {
  /// UNDOCUMENTED here: the content is read with the words of the label, and the label is still an element of its own.
  nonisolated public func accessibilityLabeledPair<ID: Hashable>(role: AccessibilityLabeledPairRole, id: ID, in namespace: Namespace.ID) -> some View {
    _apxSaying { _, v in v.pairs.append(_ApxPairPlace(v, role, AnyHashable(id), namespace)) }
  }
}
#endif

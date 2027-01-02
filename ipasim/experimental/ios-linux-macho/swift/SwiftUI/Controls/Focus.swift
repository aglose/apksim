// Focus: who has the keyboard. A field takes the links of the `focused` modifiers around it, and tells them when it gets the focus and
// loses it; a FocusState that an app sets has its field get or give up the focus.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import Observation
import UIKit

/// A control that can have the keyboard. Its node.
protocol _ApxFocusable: _ApxNode {
  var responder: UIResponder { get }
  /// A `focusable` right around a field: what is meant for the two goes to the field, or no keyboard would come.
  var isAroundField: Bool { get }
}
extension _ApxFocusable { var isAroundField: Bool { false } }
/// One `focused` modifier.
class _ApxFocusLink {
  let outer: _ApxFocusLink?
  private struct Weak { weak var field: _ApxFocusable? }
  private var inside: [Weak] = []
  /// The one of those inside that has the focus.
  private(set) weak var holder: _ApxFocusable?
  init(_ o: _ApxFocusLink?) { outer = o }
  /// The first field inside is the one that gets the focus.
  final var field: _ApxFocusable? { let all = inside.lazy.compactMap(\.field).filter(\.isAlive); return all.first { !$0.isAroundField } ?? all.first }
  final func take(_ f: _ApxFocusable) {
    if !inside.contains(where: { $0.field === f }) {
      let was = field
      inside.removeAll { $0.field == nil }; inside.append(Weak(field: f))
      if field !== was { came() }
    }
    outer?.take(f)
  }
  final func drop(_ f: _ApxFocusable) { inside.removeAll { $0.field === f }; outer?.drop(f) }
  final func changed(_ has: Bool, _ f: _ApxFocusable) { if has { holder = f } else if holder === f { holder = nil }; focusChanged(has); outer?.changed(has, f) }
  /// How often an app has asked for the focus where this link shows it.
  var requests: Int { outer?.requests ?? 0 }
  func came() {}
  func focusChanged(_ has: Bool) {}
}
extension EnvironmentValues {
  private enum Links {}
  var focusLink: _ApxFocusLink? { get { self[_ApxKey(Links.self, nil)] } set { self[_ApxKey(Links.self, nil)] = newValue } }
  /// Whether the nearest `focusable` view or field around has the keyboard.
  public var isFocused: Bool { focusHere ?? focusLink?.holder?.responder.isFirstResponder ?? false }
}
/// A modifier with an object of its own that stands in the environment of what is inside.
final class _ApxFocusLinkNode<L: _ApxFocusLink>: _ApxNode {
  let link: L
  private var from: _ApxEnvironmentEntry?, inner: EnvironmentValues
  init(_ l: L, _ cx: _ApxContext) { link = l; from = cx.environment.head; inner = cx.environment; inner.focusLink = l; super.init(cx) }
  static func make<C: View>(_ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ new: (_ApxFocusLink?) -> L, _ tune: (L) -> Void) -> _ApxNode {
    // Another link around it: rare, and then this is a new one.
    let outer = cx.environment.focusLink
    let n = (old as? _ApxFocusLinkNode<L>).flatMap { $0.link.outer === outer ? $0 : nil } ?? _ApxFocusLinkNode(new(outer), cx)
    if n.from !== cx.environment.head { n.from = cx.environment.head; n.inner = cx.environment; n.inner.focusLink = n.link }
    n.context = cx; tune(n.link)
    var down = cx; down.environment = n.inner
    n.only(c, down); return n
  }
}

// MARK: FocusState

@frozen @propertyWrapper public struct FocusState<Value: Hashable>: DynamicProperty {   // LAYOUT: probed
  @frozen @propertyWrapper public struct Binding {                                       // LAYOUT: probed
    @usableFromInline var _binding: SwiftUI.Binding<Value>
    public var wrappedValue: Value { get { _binding.wrappedValue } nonmutating set { _binding.wrappedValue = newValue } }
    public var projectedValue: FocusState<Value>.Binding { self }
  }
  @usableFromInline var _value: Value
  @usableFromInline var _location: _ApxLocation<Value>?
  @usableFromInline var _none: Value
  public init() where Value == Bool { _value = false; _none = false }
  public init<T: Hashable>() where Value == T? { _value = nil; _none = nil }
  public var wrappedValue: Value {
    get { _location?.get() ?? _value }
    nonmutating set { _location?.set(newValue, Transaction.current) }
  }
  public var projectedValue: FocusState<Value>.Binding { Binding(_binding: SwiftUI.Binding(location: _location ?? _ApxConstantLocation(_value), value: wrappedValue)) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxFocusBox<Value> ?? _ApxFocusBox(_value, _none, o)
    o.slots[slot] = b; _location = b
  }
}
/// The state, and the links of the fields that show it.
final class _ApxFocusBox<V: Hashable>: _ApxLocation<V> {
  private var value: V
  let none: V
  private(set) var requests = 0
  private weak var owner: _ApxNode?
  private var links: [Weak] = []
  private struct Weak { weak var link: _ApxValueLink<V>? }
  init(_ v: V, _ n: V, _ o: _ApxNode) { value = v; none = n; owner = o }
  override func get() -> V { value }
  /// The app wants the focus there. The field may come with the same change of the screen: so once that is right.
  override func set(_ v: V, _ t: Transaction) {
    if v != none { requests += 1 }
    let was = value
    value = v
    if _apxSame(was, v) { return }
    owner?.invalidate(t); applyLater()
  }
  func applyLater() { owner?.after(.presentation) { [weak self] in self?.apply() } }
  func apply() {
    links.removeAll { $0.link == nil }
    let all = links.compactMap(\.link)
    if let l = all.first(where: { $0.value == value }), let f = l.field {
      if !(l.holder?.responder.isFirstResponder ?? false) { _ = f.responder.becomeFirstResponder() }
    } else if value == none {                                                    // of several fields in one `focused` whichever has it
      for l in all { if let r = l.holder?.responder, r.isFirstResponder { r.resignFirstResponder() } }
    }                                                                            // else: no field of that value yet; `came` tells
  }
  func add(_ l: _ApxValueLink<V>) { if !links.contains(where: { $0.link === l }) { links.append(Weak(link: l)) } }
  /// A field did it by itself.
  func moved(_ v: V, _ has: Bool) {
    let new = has ? v : value == v ? none : value
    let was = value
    value = new
    if !_apxSame(was, new) { owner?.invalidate(Transaction()) }
  }
  /// A field that is new on the screen: it may be the one that the app asked for.
  func came(_ l: _ApxValueLink<V>) { if l.value == value && value != none { applyLater() } }
}
final class _ApxValueLink<V: Hashable>: _ApxFocusLink {
  var value: V?
  weak var box: _ApxFocusBox<V>?
  override var requests: Int { super.requests + (box.flatMap { $0.get() == value ? $0.requests : 0 } ?? 0) }
  override func came() { box?.came(self) }
  override func focusChanged(_ has: Bool) { if let value { box?.moved(value, has) } }
}
struct _ApxFocusedModifier<V: Hashable>: ViewModifier {
  typealias Body = Never
  let binding: Binding<V>, value: V
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxFocusLinkNode.make(c, old, cx, { _ApxValueLink<V>($0) }) { l in
      l.value = m.value
      if let b = m.binding.location as? _ApxFocusBox<V> { l.box = b; b.add(l) }
    }
  }
}
extension View {
  nonisolated public func focused<V: Hashable>(_ binding: FocusState<V>.Binding, equals value: V) -> some View { modifier(_ApxFocusedModifier(binding: binding._binding, value: value)) }
  nonisolated public func focused(_ condition: FocusState<Bool>.Binding) -> some View { modifier(_ApxFocusedModifier(binding: condition._binding, value: true)) }
  nonisolated public func defaultFocus<V: Hashable>(_ binding: FocusState<V>.Binding, _ value: V, priority: DefaultFocusEvaluationPriority = .automatic) -> some View {
    modifier(_ApxDefaultFocus(binding: binding, value: value))
  }
  /// There is no effect to turn off: a field shows its focus by the cursor.
  nonisolated public func focusEffectDisabled(_ disabled: Bool = true) -> some View { self }
}
public struct FocusInteractions: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static var activate: FocusInteractions { FocusInteractions(rawValue: 1) }
  public static var edit: FocusInteractions { FocusInteractions(rawValue: 2) }
  public static var automatic: FocusInteractions { [.activate, .edit] }
}
public struct DefaultFocusEvaluationPriority: Sendable {
  let isUser: Bool
  public static let automatic = DefaultFocusEvaluationPriority(isUser: false), userInitiated = DefaultFocusEvaluationPriority(isUser: true)
}
/// When the view comes: the field gets the focus unless another one has it.
struct _ApxDefaultFocus<V: Hashable>: ViewModifier {
  let binding: FocusState<V>.Binding, value: V
  func body(content: Content) -> some View {
    content.onAppear { if let b = binding._binding.location as? _ApxFocusBox<V>, b.get() == b.none { b.set(value, Transaction()) } }
  }
}

// MARK: FocusedValue

public protocol FocusedValueKey { associatedtype Value }
public struct FocusedValues {
  var values: [ObjectIdentifier: Any] = [:]
  public subscript<K: FocusedValueKey>(key: K.Type) -> K.Value? {
    get { values[ObjectIdentifier(key)] as? K.Value }
    set { values[ObjectIdentifier(key)] = newValue }
  }
}
extension FocusedValues: Equatable { public static func == (a: FocusedValues, b: FocusedValues) -> Bool { a.values.count == b.values.count && a.values.allSatisfy { k, v in b.values[k].map { _apxSame($0, v) } ?? false } } }
extension Observable { public static var focusedValueKey: WritableKeyPath<FocusedValues, Self?> { \FocusedValues[observable: _ApxObjectKey<Self>()] } }
extension FocusedValues { subscript<T>(observable key: _ApxObjectKey<T>) -> T? { get { values[ObjectIdentifier(T.self)] as? T } set { values[ObjectIdentifier(T.self)] = newValue } } }
/// What the views on the screen offer, and who reads it. UNDOCUMENTED: of several the last one that came counts, and for `focusedValue` only
/// those around the field that has the focus.
final class _ApxFocusedStore {
  nonisolated(unsafe) static let shared = _ApxFocusedStore()
  private struct Reader { weak var node: _ApxNode? }
  private var offers: [_ApxOfferLink] = [], readers: [ObjectIdentifier: Reader] = [:]
  private(set) var values = FocusedValues()
  func add(_ o: _ApxOfferLink) { if !offers.contains(where: { $0 === o }) { offers.append(o) }; changed() }
  func remove(_ o: _ApxOfferLink) { offers.removeAll { $0 === o }; changed() }
  func changed() {
    var v = FocusedValues()
    for o in offers where o.isScene || o.hasFocus { o.apply(&v) }
    if v == values { return }
    values = v
    for (k, r) in readers { if let n = r.node, n.isAlive { n.invalidate(Transaction()) } else { readers[k] = nil } }
  }
  func read(by n: _ApxNode) -> FocusedValues { readers[ObjectIdentifier(n)] = Reader(node: n); return values }
}
final class _ApxOfferLink: _ApxFocusLink {
  var isScene = false, hasFocus = false, apply: (inout FocusedValues) -> Void = { _ in }
  override func focusChanged(_ has: Bool) { hasFocus = has; _ApxFocusedStore.shared.changed() }
}
struct _ApxOffer: ViewModifier {
  typealias Body = Never
  let isScene: Bool, apply: (inout FocusedValues) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = _ApxFocusLinkNode.make(c, old, cx, { _ApxOfferLink($0) }) { $0.isScene = m.isScene; $0.apply = m.apply } as! _ApxFocusLinkNode<_ApxOfferLink>
    let link = n.link
    if n === old { cx.host.after(.change) { [weak link] in if link != nil { _ApxFocusedStore.shared.changed() } } } else {
      n.slots[-30] = _ApxAtEnd { _ApxFocusedStore.shared.remove(link) }
      cx.host.after(.appear) { [weak n] in if n?.isAlive ?? false { _ApxFocusedStore.shared.add(link) } }
    }
    return n
  }
}
/// In a slot of a node: runs when the node ends.
final class _ApxAtEnd { let run: () -> Void; init(_ f: @escaping () -> Void) { run = f }; deinit { run() } }
extension View {
  nonisolated public func focusedValue<V>(_ keyPath: WritableKeyPath<FocusedValues, V?>, _ value: V) -> some View { modifier(_ApxOffer(isScene: false) { $0[keyPath: keyPath] = value }) }
  nonisolated public func focusedValue<V>(_ keyPath: WritableKeyPath<FocusedValues, V?>, _ value: V?) -> some View { modifier(_ApxOffer(isScene: false) { if let value { $0[keyPath: keyPath] = value } }) }
  nonisolated public func focusedSceneValue<V>(_ keyPath: WritableKeyPath<FocusedValues, V?>, _ value: V) -> some View { modifier(_ApxOffer(isScene: true) { $0[keyPath: keyPath] = value }) }
  nonisolated public func focusedSceneValue<V>(_ keyPath: WritableKeyPath<FocusedValues, V?>, _ value: V?) -> some View { modifier(_ApxOffer(isScene: true) { if let value { $0[keyPath: keyPath] = value } }) }
  nonisolated public func focusedValue<T: AnyObject & Observable>(_ object: T?) -> some View { modifier(_ApxOffer(isScene: false) { if let object { $0[observable: _ApxObjectKey<T>()] = object } }) }
  nonisolated public func focusedSceneValue<T: AnyObject & Observable>(_ object: T?) -> some View { modifier(_ApxOffer(isScene: true) { if let object { $0[observable: _ApxObjectKey<T>()] = object } }) }
}
@propertyWrapper public struct FocusedValue<Value>: DynamicProperty {
  public enum Content { case keyPath(KeyPath<FocusedValues, Value?>), value(Value?) }
  public internal(set) var content: Content
  public init(_ keyPath: KeyPath<FocusedValues, Value?>) { content = .keyPath(keyPath) }
  public init(_ objectType: Value.Type) where Value: AnyObject, Value: Observable { content = .keyPath(\FocusedValues[observable: _ApxObjectKey<Value>()]) }
  public var wrappedValue: Value? { if case .value(let v) = content { return v }; return nil }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { if case .keyPath(let k) = content { content = .value(_ApxFocusedStore.shared.read(by: o)[keyPath: k]) } }
}
@propertyWrapper public struct FocusedBinding<Value>: DynamicProperty {
  var content: FocusedValue<Binding<Value>>
  public init(_ keyPath: KeyPath<FocusedValues, Binding<Value>?>) { content = FocusedValue(keyPath) }
  public var wrappedValue: Value? { get { content.wrappedValue?.wrappedValue } nonmutating set { if let v = newValue { content.wrappedValue?.wrappedValue = v } } }
  public var projectedValue: Binding<Value?> { Binding(get: { self.wrappedValue }, set: { self.wrappedValue = $0 }) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { content._apxAttach(o, slot) }
}
#endif

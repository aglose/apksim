// The environment: a chain of entries, newest first. Whatever changes it has a node, so that an unchanged modifier hands down the
// same object and all below is skipped.
import Combine
import Foundation
import Observation

final class _ApxEnvironmentEntry {
  let key: ObjectIdentifier, value: Any, next: _ApxEnvironmentEntry?
  init(_ k: ObjectIdentifier, _ v: Any, _ n: _ApxEnvironmentEntry?) { key = k; value = v; next = n }
}
public protocol EnvironmentKey {
  associatedtype Value
  static var defaultValue: Value { get }
  static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool
}
extension EnvironmentKey { public static func _valuesEqual(_ lhs: Value, _ rhs: Value) -> Bool { _apxSame(lhs, rhs) } }

public struct EnvironmentValues: CustomStringConvertible {
  var head: _ApxEnvironmentEntry?
  public init() {}
  func entry(_ k: ObjectIdentifier) -> Any? {
    var e = head
    while let x = e { if x.key == k { return x.value }; e = x.next }
    return nil
  }
  mutating func enter(_ k: ObjectIdentifier, _ v: Any) { head = _ApxEnvironmentEntry(k, v, head) }
  public subscript<K: EnvironmentKey>(key: K.Type) -> K.Value {
    get { if let v = entry(ObjectIdentifier(key)) { return v as! K.Value }; return K.defaultValue }
    set {
      // Setting what is there already changes nothing: a modifier that always writes the same must not wake everything below.
      if let v = entry(ObjectIdentifier(key)) as? K.Value, _apxSame(v, newValue) { return }
      enter(ObjectIdentifier(key), newValue)
    }
  }
  public var description: String {
    var out: [String] = [], e = head
    while let x = e { out.append("\(x.value)"); e = x.next }
    return "[" + out.joined(separator: ", ") + "]"
  }
}

// Objects by their type: what `environmentObject(_:)` and `environment(_:)` with an @Observable object set.
extension EnvironmentValues {
  /// `T` is an ObservableObject; the key in the path below.
  subscript<T: AnyObject>(object key: _ApxObjectKey<T>) -> T? {
    get { entry(ObjectIdentifier(T.self)) as? T }
    set { if let newValue, entry(ObjectIdentifier(T.self)) as? T !== newValue { enter(ObjectIdentifier(T.self), newValue) } }
  }
  @available(iOS 17, *)
  public subscript<T: AnyObject & Observable>(objectType: T.Type) -> T? {
    get { self[object: _ApxObjectKey<T>()] }
    set { self[object: _ApxObjectKey<T>()] = newValue }
  }
}
struct _ApxObjectKey<T>: Hashable {}
extension ObservableObject {
  public static var environmentStore: WritableKeyPath<EnvironmentValues, Self?> { \EnvironmentValues[object: _ApxObjectKey<Self>()] }
}

final class _ApxEnvironmentNode<M>: _ApxNode {
  var modifier: M, from: _ApxEnvironmentEntry?, inner: EnvironmentValues
  init(_ m: M, _ cx: _ApxContext, _ change: (inout EnvironmentValues) -> Void) {
    modifier = m; from = cx.environment.head; inner = cx.environment; change(&inner); super.init(cx)
  }
  static func make<C: View>(_ m: M, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ change: (inout EnvironmentValues) -> Void) -> _ApxNode {
    let n = old as? _ApxEnvironmentNode<M> ?? _ApxEnvironmentNode(m, cx, change)
    var turns = n !== old && n.inner.layoutDirection != cx.environment.layoutDirection
    if n.from !== cx.environment.head || !_apxSame(n.modifier, m) {
      let was = n.inner.layoutDirection
      n.modifier = m; n.from = cx.environment.head; n.inner = cx.environment; change(&n.inner)
      turns = turns || was != n.inner.layoutDirection
    }
    n.context = cx
    var down = cx; down.environment = n.inner
    n.only(c, down)
    if turns { n.directionChanged() }
    return n
  }
}

@frozen public struct _EnvironmentKeyWritingModifier<Value>: ViewModifier {      // LAYOUT: probed
  public typealias Body = Never
  public var keyPath: WritableKeyPath<EnvironmentValues, Value>
  public var value: Value
  @inlinable public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, value: Value) { self.keyPath = keyPath; self.value = value }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { $0[keyPath: m.keyPath] = m.value }
  }
}
@frozen public struct _EnvironmentKeyTransformModifier<Value>: ViewModifier {    // LAYOUT: probed
  public typealias Body = Never
  public var keyPath: WritableKeyPath<EnvironmentValues, Value>
  public var transform: (inout Value) -> Void
  @inlinable public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void) { self.keyPath = keyPath; self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { m.transform(&$0[keyPath: m.keyPath]) }
  }
}
extension View {
  @inlinable nonisolated public func environment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> some View {
    modifier(_EnvironmentKeyWritingModifier(keyPath: keyPath, value: value))
  }
  @available(iOS 17, *)
  nonisolated public func environment<T: AnyObject & Observable>(_ object: T?) -> some View {
    modifier(_EnvironmentKeyWritingModifier<T?>(keyPath: \EnvironmentValues[object: _ApxObjectKey<T>()], value: object))
  }
  @inlinable nonisolated public func environmentObject<T: ObservableObject>(_ object: T) -> some View {
    environment(T.environmentStore, object)
  }
  @inlinable nonisolated public func transformEnvironment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, transform: @escaping (inout V) -> Void) -> some View {
    modifier(_EnvironmentKeyTransformModifier(keyPath: keyPath, transform: transform))
  }
}

@frozen @propertyWrapper public struct Environment<Value>: DynamicProperty {     // LAYOUT: probed
  @usableFromInline @frozen enum Content { case keyPath(KeyPath<EnvironmentValues, Value>), value(Value) }
  @usableFromInline var content: Content
  @inlinable public init(_ keyPath: KeyPath<EnvironmentValues, Value>) { content = .keyPath(keyPath) }
  @available(iOS 17, *)
  public init(_ objectType: Value.Type) where Value: AnyObject & Observable { content = .keyPath(\EnvironmentValues[needed: _ApxObjectKey<Value>()]) }
  @available(iOS 17, *)
  public init<T: AnyObject & Observable>(_ objectType: T.Type) where Value == T? { content = .keyPath(\EnvironmentValues[object: _ApxObjectKey<T>()]) }
  // Inlined into apps, as the imports of real ones show: so the value has to be in the property itself when `body` runs.
  @inlinable public var wrappedValue: Value {
    switch content {
    case .value(let v): return v
    case .keyPath(let k): return EnvironmentValues()[keyPath: k]        // outside of a view's body
    }
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { if case .keyPath(let k) = content { content = .value(o.context.environment[keyPath: k]) } }
}
extension EnvironmentValues {
  subscript<T: AnyObject>(needed key: _ApxObjectKey<T>) -> T {
    guard let o = self[object: key] else { fatalError("No Observable object of type \(T.self) found. A View.environmentObject(_:) for \(T.self) may be missing as an ancestor of this view.") }
    return o
  }
}

/// The key of a value of the environment that has a name in `EnvironmentValues`: `self[_ApxKey(Tag.self, default)]` in its accessor.
/// `Tag` is any type of the owner's own, one for each value.
public struct _ApxKey<Tag, Value> {
  let value: () -> Value
  init(_ t: Tag.Type, _ v: @autoclosure @escaping () -> Value) { value = v }
}
extension EnvironmentValues {
  subscript<Tag, Value>(k: _ApxKey<Tag, Value>) -> Value {
    get { if let v = entry(ObjectIdentifier(Tag.self)) { return v as! Value }; return k.value() }
    set { if let v = entry(ObjectIdentifier(Tag.self)) as? Value, _apxSame(v, newValue) { return }; enter(ObjectIdentifier(Tag.self), newValue) }
  }
}

public enum LayoutDirection: Hashable, CaseIterable, Sendable { case leftToRight, rightToLeft }
extension EnvironmentValues {
  private enum Direction {}
  private enum Enabled {}
  public var layoutDirection: LayoutDirection {
    get { self[_ApxKey(Direction.self, .leftToRight)] }
    set { self[_ApxKey(Direction.self, .leftToRight)] = newValue }
  }
  /// Set by `disabled(_:)`, which never enables what is around it disabled (Controls/).
  public var isEnabled: Bool {
    get { self[_ApxKey(Enabled.self, true)] }
    set { self[_ApxKey(Enabled.self, true)] = newValue }
  }
}

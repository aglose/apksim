// Dynamic properties: what a body reads and can write. The kernel attaches them to a node's slots before the body runs.
import Foundation
import Observation

public struct _DynamicPropertyBuffer { var a = 0 }
public protocol DynamicProperty {
  static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs)
  static var _propertyBehaviors: UInt32 { get }
  mutating func update()
  static var _propertyStorageSize: Int? { get }
#if !APX_CLIENT
  /// Before `body`, on the copy that `body` runs on. `slot` is where `owner.slots` keeps what has to live on.
  mutating func _apxAttach(_ owner: _ApxNode, _ slot: Int)
#endif
}
extension DynamicProperty {
  public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs) { _apxNotRun("_makeProperty") }
  public static var _propertyBehaviors: UInt32 { 0 }
  public static var _propertyStorageSize: Int? { nil }
  public mutating func update() {}
  public mutating func _apxAttach(_ owner: _ApxNode, _ slot: Int) { _apxAttachProperties(of: &self, owner, slot); update() }
}

/// Something a body reads and that can change. A native Swift class: the frozen types below hold it, and apps copy them.
open class _ApxLocation<Value> {
  public init() {}
  open func get() -> Value { fatalError("a location without a value") }
  open func set(_ v: Value, _ t: Transaction) {}
  /// Does the other one lead to the same place? Then a binding is the same as the one before if its value is.
  func leadsTo(_ o: AnyObject) -> Bool { self === o }
}
/// State of a node. Any thread may read and write it.
final class _ApxStateBox<V>: _ApxLocation<V> {
  private var value: V
  private weak var owner: _ApxNode?
  init(_ v: V, _ o: _ApxNode) { value = v; owner = o }
  override func get() -> V { _apxLock.lock(); defer { _apxLock.unlock() }; return value }
  override func set(_ v: V, _ t: Transaction) {
    let isSame = _apxIsMain() && _apxSame(get(), v)     // then no view needs to run; the value counts in any case
    var old = v                                       // let go of outside of the lock: a deinit may set state itself
    _apxLock.lock(); swap(&old, &value); _apxLock.unlock()
    if !isSame { owner?.invalidate(t) }
  }
}
final class _ApxPathLocation<B, V>: _ApxLocation<V> {
  let base: _ApxLocation<B>, path: WritableKeyPath<B, V>
  init(_ b: _ApxLocation<B>, _ p: WritableKeyPath<B, V>) { base = b; path = p }
  override func get() -> V { base.get()[keyPath: path] }
  override func set(_ v: V, _ t: Transaction) { var b = base.get(); b[keyPath: path] = v; base.set(b, t) }
  override func leadsTo(_ o: AnyObject) -> Bool { (o as? _ApxPathLocation).map { $0.path == path && base.leadsTo($0.base) } ?? false }
}
/// A property of an object, which tells its own observers.
final class _ApxObjectLocation<O: AnyObject, V>: _ApxLocation<V> {
  let object: O, path: ReferenceWritableKeyPath<O, V>
  init(_ o: O, _ p: ReferenceWritableKeyPath<O, V>) { object = o; path = p }
  override func get() -> V { object[keyPath: path] }
  override func set(_ v: V, _ t: Transaction) { withTransaction(t) { object[keyPath: path] = v } }
  override func leadsTo(_ o: AnyObject) -> Bool { (o as? _ApxObjectLocation).map { $0.path == path && $0.object === object } ?? false }
}
final class _ApxClosureLocation<V>: _ApxLocation<V> {
  let g: () -> V, s: (V, Transaction) -> Void
  init(_ g: @escaping () -> V, _ s: @escaping (V, Transaction) -> Void) { self.g = g; self.s = s }
  override func get() -> V { g() }
  override func set(_ v: V, _ t: Transaction) { withTransaction(t) { s(v, t) } }
}
final class _ApxConstantLocation<V>: _ApxLocation<V> {
  let value: V
  init(_ v: V) { value = v }
  override func get() -> V { value }
  override func leadsTo(_ o: AnyObject) -> Bool { o is _ApxConstantLocation }            // the values are compared beside it
}

@frozen @propertyWrapper public struct State<Value>: DynamicProperty {           // LAYOUT: probed
  @usableFromInline var _value: Value
  @usableFromInline var _location: _ApxLocation<Value>?
  public init(wrappedValue value: Value) { _value = value; _location = nil }
  @inlinable public init(initialValue value: Value) { self.init(wrappedValue: value) }
  public var wrappedValue: Value {
    get { _location?.get() ?? _value }
    nonmutating set { _location?.set(newValue, Transaction.current) }            // before it is in a view: nothing, as documented
  }
  public var projectedValue: Binding<Value> { Binding(location: _location ?? _ApxConstantLocation(_value), value: wrappedValue) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxStateBox<Value> ?? _ApxStateBox(_value, o)
    o.slots[slot] = b; _location = b
  }
}
extension State where Value: ExpressibleByNilLiteral { @inlinable public init() { self.init(wrappedValue: nil) } }

/// State whose first value is made when the view is first attached, not each time that the parent makes the view: what `@State` is in apps
/// built with the SDK of iOS 27. They hold it themselves, so its fields are a part of the interface: `Storage`, whose metadata and first
/// case they ask the library for, and a second one, a Swift object that they retain. That is from the names they import: of the declarations
/// that make sense, compiled here in programs of our own, only this one gives an app the same, and LayoutProbe from
/// Xcode 27.2 has the same sizes and references for four types of values.
// LAYOUT: probed
@frozen @propertyWrapper public struct LazyState<Value>: DynamicProperty {
  public enum Storage { case value(Value), make(() -> Value) }
  @usableFromInline var storage: Storage
  @usableFromInline var _location: _ApxLocation<Value>?
  public init(wrappedValue: @autoclosure @escaping () -> Value) { storage = .make(wrappedValue); _location = nil }
  @inlinable public init(initialValue value: Value) { storage = .value(value); _location = nil }
  private var first: Value { switch storage { case .value(let v): return v; case .make(let f): return f() } }
  public var wrappedValue: Value {
    get { _location?.get() ?? first }
    nonmutating set { _location?.set(newValue, Transaction.current) }            // before it is in a view: nothing, as with State
  }
  public var projectedValue: Binding<Value> {
    let v = wrappedValue
    return Binding(location: _location ?? _ApxConstantLocation(v), value: v)
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxStateBox<Value> ?? _ApxStateBox(first, o)
    o.slots[slot] = b; _location = b
  }
}

@frozen @propertyWrapper @dynamicMemberLookup public struct Binding<Value> {      // LAYOUT: probed
  public var transaction: Transaction
  @usableFromInline var location: _ApxLocation<Value>
  @usableFromInline var _value: Value
  init(location: _ApxLocation<Value>, value: Value, transaction: Transaction = Transaction()) { self.transaction = transaction; self.location = location; _value = value }
  public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { self.init(location: _ApxClosureLocation(get, { v, _ in set(v) }), value: get()) }
  public init(get: @escaping () -> Value, set: @escaping (Value, Transaction) -> Void) { self.init(location: _ApxClosureLocation(get, set), value: get()) }
  public init(projectedValue: Binding<Value>) { self = projectedValue }
  public static func constant(_ value: Value) -> Binding<Value> { Binding(location: _ApxConstantLocation(value), value: value) }
  public var wrappedValue: Value {
    get { location.get() }
    nonmutating set { location.set(newValue, transaction.animation != nil || transaction.disablesAnimations ? transaction : Transaction.current) }
  }
  public var projectedValue: Binding<Value> { self }
  public subscript<Subject>(dynamicMember keyPath: WritableKeyPath<Value, Subject>) -> Binding<Subject> {
    Binding<Subject>(location: _ApxPathLocation(location, keyPath), value: location.get()[keyPath: keyPath], transaction: transaction)
  }
  public func transaction(_ transaction: Transaction) -> Binding<Value> { var b = self; b.transaction = transaction; return b }
  public func animation(_ animation: Animation? = .default) -> Binding<Value> { var b = self; b.transaction.animation = animation; return b }
}
extension Binding: DynamicProperty {
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { _value = location.get() }
}
extension Binding: _ApxComparable {
  static func same(_ a: Binding, _ b: Binding) -> Bool { a.location.leadsTo(b.location) && _apxSame(a._value, b._value) }
}
extension Binding {
  /// An optional one that holds what this one has; setting nil sets nothing.
  public init<V>(_ base: Binding<V>) where Value == V? {
    self.init(location: _ApxClosureLocation({ base.wrappedValue }, { v, t in if let v { base.location.set(v, t) } }), value: base.wrappedValue, transaction: base.transaction)
  }
  /// nil where the optional is nil now.
  public init?(_ base: Binding<Value?>) {
    guard let now = base.wrappedValue else { return nil }
    self.init(location: _ApxClosureLocation({ base.wrappedValue ?? now }, { base.location.set($0, $1) }), value: now, transaction: base.transaction)
  }
  public init<V: Hashable>(_ base: Binding<V>) where Value == AnyHashable {
    self.init(location: _ApxClosureLocation({ AnyHashable(base.wrappedValue) }, { base.location.set($0.base as! V, $1) }), value: AnyHashable(base.wrappedValue), transaction: base.transaction)
  }
}
extension Binding: Identifiable where Value: Identifiable { public var id: Value.ID { wrappedValue.id } }
extension Binding: Sequence where Value: MutableCollection {
  public typealias Element = Binding<Value.Element>
  public typealias Iterator = IndexingIterator<Binding<Value>>
  public typealias SubSequence = Slice<Binding<Value>>
}
extension Binding: Collection where Value: MutableCollection {
  public typealias Index = Value.Index
  public typealias Indices = Value.Indices
  public var startIndex: Value.Index { wrappedValue.startIndex }
  public var endIndex: Value.Index { wrappedValue.endIndex }
  public var indices: Value.Indices { wrappedValue.indices }
  public func index(after i: Value.Index) -> Value.Index { wrappedValue.index(after: i) }
  public func formIndex(after i: inout Value.Index) { wrappedValue.formIndex(after: &i) }
  /// A row that is on its way out may be asked for an element that has just been removed: it goes on with the last one it had.
  public subscript(position: Value.Index) -> Binding<Value.Element> {
    let base = self, last = _ApxLast(wrappedValue[position])
    func inside(_ c: Value) -> Bool { position >= c.startIndex && position < c.endIndex }
    return Binding<Value.Element>(location: _ApxClosureLocation(
      { let c = base.wrappedValue; if inside(c) { last.value = c[position] }; return last.value },
      { v, t in var c = base.wrappedValue; if inside(c) { c[position] = v; base.location.set(c, t) } }), value: last.value, transaction: transaction)
  }
}
private final class _ApxLast<V> { var value: V; init(_ v: V) { value = v } }
extension Binding: BidirectionalCollection where Value: BidirectionalCollection, Value: MutableCollection {
  public func index(before i: Value.Index) -> Value.Index { wrappedValue.index(before: i) }
  public func formIndex(before i: inout Value.Index) { wrappedValue.formIndex(before: &i) }
}
extension Binding: RandomAccessCollection where Value: MutableCollection, Value: RandomAccessCollection {}

@available(iOS 17, *) @dynamicMemberLookup @propertyWrapper public struct Bindable<Value> {
  var object: Value
  public var wrappedValue: Value { get { object } set { object = newValue } }
  public var projectedValue: Bindable<Value> { self }
  init(object: Value) { self.object = object }
  /// For the compiler: a view with a `@Bindable var book: Book` is made with a Book because its wrapper has an initializer from any value. The
  /// one that is then called is in the extension.
  @available(*, unavailable, message: "The wrapped value must be an object that conforms to Observable")
  public init(wrappedValue: Value) { fatalError() }
}
@available(iOS 17, *) extension Bindable where Value: AnyObject {
  public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>) -> Binding<Subject> {
    Binding<Subject>(location: _ApxObjectLocation(wrappedValue, keyPath), value: wrappedValue[keyPath: keyPath])
  }
}
@available(iOS 17, *) extension Bindable where Value: AnyObject, Value: Observable {
  public init(wrappedValue: Value) { self = Bindable(object: wrappedValue) }
  public init(_ wrappedValue: Value) { self = Bindable(object: wrappedValue) }
  public init(projectedValue: Bindable<Value>) { self = projectedValue }
}
@available(iOS 17, *) extension Bindable: Identifiable where Value: Identifiable { public var id: Value.ID { wrappedValue.id } }

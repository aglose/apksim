// @AppStorage and @SceneStorage: values of the user defaults that a view follows, whoever writes them.
import Combine
import Foundation
import UIKit

/// How a type stands in the defaults. nil of `read` is "nothing there, or nothing of this type": the property's own first value counts.
struct _ApxDefaultsForm<Value> {
  let read: (UserDefaults, String) -> Value?, write: (UserDefaults, String, Value) -> Void
  init(_ r: @escaping (UserDefaults, String) -> Value?, _ w: @escaping (UserDefaults, String, Value) -> Void) {
    read = { $0.object(forKey: $1) == nil ? nil : r($0, $1) }; write = w
  }
  /// The same for an optional: nil takes the value out.
  var optional: _ApxDefaultsForm<Value?> { let f = self; return .init({ f.read($0, $1) }, { s, k, v in if let v { f.write(s, k, v) } else { s.removeObject(forKey: k) } }) }
}
extension _ApxDefaultsForm {
  static var bool: _ApxDefaultsForm<Bool> { .init({ $0.bool(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static var int: _ApxDefaultsForm<Int> { .init({ $0.integer(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static var double: _ApxDefaultsForm<Double> { .init({ $0.double(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static var string: _ApxDefaultsForm<String> { .init({ $0.string(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static var url: _ApxDefaultsForm<URL> { .init({ $0.url(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static var data: _ApxDefaultsForm<Data> { .init({ $0.data(forKey: $1) }, { $0.set($2, forKey: $1) }) }
  static func columns<R: Identifiable>() -> _ApxDefaultsForm<TableColumnCustomization<R>> { .init({ $0.string(forKey: $1).flatMap(TableColumnCustomization<R>.init(written:)) }, { $0.set($2.written, forKey: $1) }) }
  static var tabs: _ApxDefaultsForm<TabViewCustomization> { .init({ $0.string(forKey: $1).flatMap(TabViewCustomization.init(written:)) }, { $0.set($2.written, forKey: $1) }) }
  static func raw<R: RawRepresentable>(_ f: _ApxDefaultsForm<R.RawValue>) -> _ApxDefaultsForm<R> { .init({ f.read($0, $1).flatMap(R.init(rawValue:)) }, { f.write($0, $1, $2.rawValue) }) }
}

/// The value under a key: what the property holds, and from the first body on what its place in the tree keeps. Any thread may use it.
@usableFromInline class _ApxStored<Value>: _ApxLocation<Value>, _ApxComparable {
  let key: String, first: Value, given: UserDefaults?, form: _ApxDefaultsForm<Value>, store: UserDefaults
  private weak var node: _ApxNode?
  private var last: NSObject?, isFollowing = false, isWriting = false   // under _apxLock
  /// Of the ObservableObject that the property stands in, if it does.
  private var willChange: ObservableObjectPublisher?

  init(_ k: String, _ v: Value, _ s: UserDefaults?, _ f: _ApxDefaultsForm<Value>, in d: UserDefaults? = nil) { key = k; first = v; given = s; form = f; store = s ?? d ?? .standard }
  deinit { if isFollowing { _ApxDefaultsCenter.shared.forget(ObjectIdentifier(self)) } }

  override func get() -> Value { form.read(store, key) ?? first }
  override func set(_ v: Value, _ t: Transaction) {
    _apxLock.lock(); isWriting = true; let p = willChange; _apxLock.unlock()
    withTransaction(t) { p?.send(); form.write(store, key, v) }              // the defaults tell of it before they return
    _apxLock.lock(); isWriting = false; _apxLock.unlock()
  }
  override func leadsTo(_ o: AnyObject) -> Bool { (o as? _ApxStored).map { $0.key == key && $0.store === store } ?? false }
  @usableFromInline static func same(_ a: _ApxStored, _ b: _ApxStored) -> Bool { a.key == b.key && a.given === b.given && _apxSame(a.first, b.first) }

  func follow(_ n: _ApxNode) { node = n; follow() }
  private func follow() {
    let now = store.object(forKey: key) as? NSObject
    _apxLock.lock()
    let begins = !isFollowing
    if begins { last = now; isFollowing = true }
    _apxLock.unlock()
    if begins { _ApxDefaultsCenter.shared.follow(self) }
  }
  func observe(_ p: ObservableObjectPublisher?) -> ObservableObjectPublisher? {
    _apxLock.lock()
    let begins = willChange == nil && p != nil
    if begins { willChange = p }
    let r = willChange
    _apxLock.unlock()
    if begins { follow() }
    return r
  }
  /// The place that the property has in a node, made anew when the parent gives another key, store or first value.
  func attached(_ o: _ApxNode, _ slot: Int, in d: UserDefaults?) -> _ApxStored {
    if let was = o.slots[slot] as? _ApxStored, _ApxStored.same(was, self), was.store === given ?? d ?? .standard { was.follow(o); return was }
    let new = _ApxStored(key, first, given, form, in: d)
    o.slots[slot] = new; new.follow(o); return new
  }
}
private protocol _ApxDefaultsFollower: AnyObject { func look() }
extension _ApxStored: _ApxDefaultsFollower {
  fileprivate func look() {
    let now = store.object(forKey: key) as? NSObject
    _apxLock.lock()
    let changed = !(now == last), p = isWriting ? nil : willChange
    var old = now; swap(&old, &last)
    _apxLock.unlock()
    if changed { p?.send(); node?.invalidate() }
  }
}
/// One observer for all: the defaults say that they changed, not what.
private final class _ApxDefaultsCenter: @unchecked Sendable {
  static let shared = _ApxDefaultsCenter()
  private struct Entry { weak var it: (any _ApxDefaultsFollower)? }
  private var all: [ObjectIdentifier: Entry] = [:]
  private init() {
    // Of any object: another one of the same suite writes into the same values.
    NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [unowned self] _ in
      _apxLock.lock(); let now = self.all.values.compactMap(\.it); _apxLock.unlock()
      for f in now { f.look() }
    }
  }
  func follow(_ f: any _ApxDefaultsFollower) { _apxLock.lock(); all[ObjectIdentifier(f)] = Entry(it: f); _apxLock.unlock() }
  func forget(_ id: ObjectIdentifier) { _apxLock.lock(); all[id] = nil; _apxLock.unlock() }
}

@frozen @propertyWrapper public struct AppStorage<Value>: DynamicProperty {       // LAYOUT: probed
  @usableFromInline var _apx: _ApxStored<Value>
  init(_ v: Value, _ key: String, _ s: UserDefaults?, _ f: _ApxDefaultsForm<Value>) { _apx = _ApxStored(key, v, s, f) }
  public var wrappedValue: Value { get { _apx.get() } nonmutating set { _apx.set(newValue, Transaction.current) } }
  public var projectedValue: Binding<Value> { Binding(location: _apx, value: _apx.get()) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { _apx = _apx.attached(o, slot, in: o.context.environment.defaultAppStorage) }
}
/// In an ObservableObject it tells the object's observers, as @Published does.
extension AppStorage: _ApxObservableProperty {
  public static func _apxObserve(_ property: UnsafeMutableRawPointer, _ publisher: ObservableObjectPublisher?) -> ObservableObjectPublisher? {
    property.assumingMemoryBound(to: AppStorage.self).pointee._apx.observe(publisher)
  }
}
extension AppStorage {
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool { self.init(wrappedValue, key, store, .bool) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int { self.init(wrappedValue, key, store, .int) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double { self.init(wrappedValue, key, store, .double) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String { self.init(wrappedValue, key, store, .string) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == URL { self.init(wrappedValue, key, store, .url) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Data { self.init(wrappedValue, key, store, .data) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == Int { self.init(wrappedValue, key, store, .raw(.int)) }
  public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == String { self.init(wrappedValue, key, store, .raw(.string)) }
  public init(wrappedValue: Value = TabViewCustomization(), _ key: String, store: UserDefaults? = nil) where Value == TabViewCustomization { self.init(wrappedValue, key, store, .tabs) }
  public init<R: Identifiable>(wrappedValue: Value = TableColumnCustomization<R>(), _ key: String, store: UserDefaults? = nil) where Value == TableColumnCustomization<R> { self.init(wrappedValue, key, store, _ApxDefaultsForm<Value>.columns()) }
}
extension AppStorage where Value: ExpressibleByNilLiteral {
  public init(_ key: String, store: UserDefaults? = nil) where Value == Bool? { self.init(nil, key, store, .bool.optional) }
  public init(_ key: String, store: UserDefaults? = nil) where Value == Int? { self.init(nil, key, store, .int.optional) }
  public init(_ key: String, store: UserDefaults? = nil) where Value == Double? { self.init(nil, key, store, .double.optional) }
  public init(_ key: String, store: UserDefaults? = nil) where Value == String? { self.init(nil, key, store, .string.optional) }
  public init(_ key: String, store: UserDefaults? = nil) where Value == URL? { self.init(nil, key, store, .url.optional) }
  public init(_ key: String, store: UserDefaults? = nil) where Value == Data? { self.init(nil, key, store, .data.optional) }
  public init<R>(_ key: String, store: UserDefaults? = nil) where Value == R?, R: RawRepresentable, R.RawValue == String { self.init(nil, key, store, _ApxDefaultsForm<R>.raw(.string).optional) }
  public init<R>(_ key: String, store: UserDefaults? = nil) where Value == R?, R: RawRepresentable, R.RawValue == Int { self.init(nil, key, store, _ApxDefaultsForm<R>.raw(.int).optional) }
}

extension EnvironmentValues {
  private enum Defaults {}
  var defaultAppStorage: UserDefaults? { get { self[_ApxKey(Defaults.self, nil)] } set { self[_ApxKey(Defaults.self, nil)] = newValue } }
}
extension View {
  /// Where the @AppStorage properties below keep their values, those without a store of their own.
  nonisolated public func defaultAppStorage(_ store: UserDefaults) -> some View { environment(\.defaultAppStorage, store) }
}
extension Scene {
  nonisolated public func defaultAppStorage(_ store: UserDefaults) -> some Scene { _ApxSceneEnvironment(scene: self) { $0.defaultAppStorage = store } }
}

// MARK: @SceneStorage

/// The values of the scene are defaults of their own, in a file beside the app's.
/// UNDOCUMENTED: when they are given up. Here they are there again after each start, as a phone does it for a scene that it ended itself.
private let _apxSceneValues = UserDefaults(suiteName: (Bundle.main.bundleIdentifier ?? "app") + ".scene-storage") ?? .standard

@frozen @propertyWrapper public struct SceneStorage<Value>: DynamicProperty {
  // LAYOUT: probed. Two words of which the second is a reference, twice, the value, and two references; which of them is what is ours.
  @usableFromInline var _key: String
  @usableFromInline var _domain = ""
  @usableFromInline var _value: Value
  @usableFromInline var _apx: _ApxStored<Value>?
  @usableFromInline var _more: AnyLocation<Value>?
  init(_ v: Value, _ key: String, _ f: _ApxDefaultsForm<Value>) { _key = key; _value = v; _apx = _ApxStored(key, v, _apxSceneValues, f) }
  public var wrappedValue: Value {
    get { _apx?.get() ?? _value }
    nonmutating set {
      if _apxIsMain(), UIApplication.shared.connectedScenes.count > 1 { _apxGap("SceneStorage, whose values all windows share") }
      _apx?.set(newValue, Transaction.current)
    }
  }
  public var projectedValue: Binding<Value> { Binding(location: _apx ?? _ApxConstantLocation(_value), value: wrappedValue) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { _apx = _apx?.attached(o, slot, in: nil) }
}
extension SceneStorage {
  public init(wrappedValue: Value, _ key: String) where Value == Bool { self.init(wrappedValue, key, .bool) }
  public init(wrappedValue: Value, _ key: String) where Value == Int { self.init(wrappedValue, key, .int) }
  public init(wrappedValue: Value, _ key: String) where Value == Double { self.init(wrappedValue, key, .double) }
  public init(wrappedValue: Value, _ key: String) where Value == String { self.init(wrappedValue, key, .string) }
  public init(wrappedValue: Value, _ key: String) where Value == URL { self.init(wrappedValue, key, .url) }
  public init(wrappedValue: Value, _ key: String) where Value == Data { self.init(wrappedValue, key, .data) }
  public init(wrappedValue: Value, _ key: String) where Value: RawRepresentable, Value.RawValue == Int { self.init(wrappedValue, key, .raw(.int)) }
  public init(wrappedValue: Value, _ key: String) where Value: RawRepresentable, Value.RawValue == String { self.init(wrappedValue, key, .raw(.string)) }
  public init(wrappedValue: Value = TabViewCustomization(), _ key: String, store: UserDefaults? = nil) where Value == TabViewCustomization { self.init(wrappedValue, key, .tabs) }
  public init<R: Identifiable>(wrappedValue: Value = TableColumnCustomization<R>(), _ key: String, store: UserDefaults? = nil) where Value == TableColumnCustomization<R> { self.init(wrappedValue, key, _ApxDefaultsForm<Value>.columns()) }
}
extension SceneStorage where Value: ExpressibleByNilLiteral {
  public init(_ key: String) where Value == Bool? { self.init(nil, key, .bool.optional) }
  public init(_ key: String) where Value == Int? { self.init(nil, key, .int.optional) }
  public init(_ key: String) where Value == Double? { self.init(nil, key, .double.optional) }
  public init(_ key: String) where Value == String? { self.init(nil, key, .string.optional) }
  public init(_ key: String) where Value == URL? { self.init(nil, key, .url.optional) }
  public init(_ key: String) where Value == Data? { self.init(nil, key, .data.optional) }
  public init<R>(_ key: String) where Value == R?, R: RawRepresentable, R.RawValue == String { self.init(nil, key, _ApxDefaultsForm<R>.raw(.string).optional) }
  public init<R>(_ key: String) where Value == R?, R: RawRepresentable, R.RawValue == Int { self.init(nil, key, _ApxDefaultsForm<R>.raw(.int).optional) }
}

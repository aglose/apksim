// Values that go up: written by a view, read by one around it after the layout.
import Foundation

public protocol PreferenceKey {
  associatedtype Value
  static var defaultValue: Value { get }
  static func reduce(value: inout Value, nextValue: () -> Value)
  static var _includesRemovedValues: Bool { get }
  static var _isReadableByHost: Bool { get }
  static func _preferenceValuesEqual(_ a: Value, _ b: Value) -> Bool
}
extension PreferenceKey {
  public static var _includesRemovedValues: Bool { false }
  public static var _isReadableByHost: Bool { false }
  public static func _preferenceValuesEqual(_ a: Value, _ b: Value) -> Bool { _apxSame(a, b) }
}
extension PreferenceKey where Value: Equatable { public static func _preferenceValuesEqual(_ a: Value, _ b: Value) -> Bool { a == b } }
extension PreferenceKey where Value: ExpressibleByNilLiteral { public static var defaultValue: Value { nil } }

/// Keys that some view has written: a reader of another one need not look through the tree.
#if canImport(UIKit)
nonisolated(unsafe) private var written: Set<ObjectIdentifier> = [ObjectIdentifier(Text.LayoutKey.self)]       // every text has it
#else
nonisolated(unsafe) private var written: Set<ObjectIdentifier> = []
#endif
func _apxWritten<K: PreferenceKey>(_: K.Type) { written.insert(ObjectIdentifier(K.self)) }

final class _ApxPreferenceNode<K: PreferenceKey>: _ApxNode {
  var value: K.Value
  init(_ v: K.Value, _ cx: _ApxContext) { value = v; super.init(cx); written.insert(ObjectIdentifier(K.self)) }
  /// Its own value in place of those below, as documented.
  override func preference<P: PreferenceKey>(_ k: P.Type) -> P.Value? { k == K.self ? (value as! P.Value) : super.preference(k) }
}
@frozen public struct _PreferenceWritingModifier<Key: PreferenceKey>: ViewModifier {              // LAYOUT: probed
  public typealias Body = Never
  public var value: Key.Value
  @inlinable public init(key: Key.Type = Key.self, value: Key.Value) { self.value = value }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
#if canImport(UIKit)
    // `preferredColorScheme` in an app is this and nothing more.
    if Key.self == PreferredColorSchemeKey.self { return _ApxPreferredScheme._apxNode(_ApxPreferredScheme(scheme: m.value as! ColorScheme?), c, old, cx) }
#endif
    let n = old as? _ApxPreferenceNode<Key> ?? _ApxPreferenceNode(m.value, cx)
    n.context = cx
    if !_apxSame(n.value, m.value) { cx.host.schedule(looking: true) }
    n.value = m.value
    n.only(c, cx); return n
  }
}
final class _ApxTransformNode<K: PreferenceKey>: _ApxNode {
  var transform: (inout K.Value) -> Void
  init(_ t: @escaping (inout K.Value) -> Void, _ cx: _ApxContext) { transform = t; super.init(cx); written.insert(ObjectIdentifier(K.self)) }
  override func preference<P: PreferenceKey>(_ k: P.Type) -> P.Value? {
    guard k == K.self else { return super.preference(k) }
    var v = super.preference(K.self) ?? K.defaultValue
    transform(&v); return (v as! P.Value)
  }
}
@frozen public struct _PreferenceTransformModifier<Key: PreferenceKey>: ViewModifier {            // LAYOUT: probed
  public typealias Body = Never
  public var transform: (inout Key.Value) -> Void
  @inlinable public init(key _: Key.Type = Key.self, transform: @escaping (inout Key.Value) -> Void) { self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxTransformNode<Key> ?? _ApxTransformNode(m.transform, cx)
    n.context = cx; n.transform = m.transform; cx.host.schedule(looking: true)
    n.only(c, cx); return n
  }
}

/// Looks after each update, and tells the value when it is another one than last time.
final class _ApxPreferenceReader<K: PreferenceKey>: _ApxWatcher {
  weak var node: _ApxNode?
  var changed: (K.Value) -> Void
  private var last: K.Value?
  /// An action is for a change that `==` sees; what is drawn from the value is made again for any.
  var isExact = false
  /// The nodes whose values it reads; else all below its node.
  var source: (() -> [_ApxNode])?
  init(_ n: _ApxNode, _ f: @escaping (K.Value) -> Void) { node = n; changed = f; super.init() }
  var value: K.Value { written.contains(ObjectIdentifier(K.self)) ? _ApxPreferenceReader.below(source?() ?? node?.below ?? []) ?? K.defaultValue : K.defaultValue }
  private static func below(_ n: [_ApxNode]) -> K.Value? {
    var r: K.Value?
    for c in n { if let v = c.preference(K.self) { if r == nil { r = v } else { K.reduce(value: &r!, nextValue: { v }) } } }
    return r
  }
  override func look() {
    let v = value
    if let last, isExact ? _apxSame(last, v) : K._preferenceValuesEqual(last, v) { return }
    last = v; changed(v)
  }
}
final class _ApxPreferenceActionNode<K: PreferenceKey>: _ApxNode {
  var action: (K.Value) -> Void = { _ in }
  private var reader: _ApxPreferenceReader<K>?
  override init(_ cx: _ApxContext) {
    super.init(cx)
    let r = _ApxPreferenceReader<K>(self) { [weak self] v in
      guard let self else { return }
      self.context.host.after(.preference) { [weak self] in if let self, self.isAlive { self.action(v) } }
    }
    reader = r; cx.host.watch(r)
  }
  override func end() { if let reader { context.host.unwatch(reader) }; reader = nil; super.end() }
}
@frozen public struct _PreferenceActionModifier<Key: PreferenceKey>: ViewModifier where Key.Value: Equatable {   // LAYOUT: probed
  public typealias Body = Never
  public var action: (Key.Value) -> Void
  @inlinable public init(action: @escaping (Key.Value) -> Void) { self.action = action }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxPreferenceActionNode<Key> ?? _ApxPreferenceActionNode(cx)
    n.context = cx; n.action = m.action
    n.only(c, cx); return n
  }
}
extension View {
  @inlinable nonisolated public func preference<K: PreferenceKey>(key: K.Type = K.self, value: K.Value) -> some View { modifier(_PreferenceWritingModifier<K>(value: value)) }
  @inlinable nonisolated public func transformPreference<K: PreferenceKey>(_ key: K.Type = K.self, _ callback: @escaping (inout K.Value) -> Void) -> some View {
    modifier(_PreferenceTransformModifier<K>(transform: callback))
  }
  nonisolated public func onPreferenceChange<K: PreferenceKey>(_ key: K.Type = K.self, perform action: @escaping (K.Value) -> Void) -> some View where K.Value: Equatable {
    modifier(_PreferenceActionModifier<K>(action: action))
  }
}

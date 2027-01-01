// Views of an ObservableObject: @StateObject, @ObservedObject, @EnvironmentObject.
import Foundation
import Combine

/// The subscription of a node to an object. `objectWillChange` is sent before the change, so the body runs later in the turn.
final class _ApxObserver: _ApxComparable {
  let object: AnyObject, subscription: AnyObject
  init<O: ObservableObject>(_ o: O, _ n: _ApxNode) {
    object = o
    let again = Again()
    subscription = _apxSubscribe(o) { [weak n] in
      n?.invalidate()
      if !_apxIsMain() { again.look { n?.invalidate() } }
    }
  }
  /// From another thread the main one may run the body before the change that was told of is made, and nothing tells of it afterwards:
  /// then the body is run again a little later, and once more for a thread that was held up.
  private final class Again: @unchecked Sendable {
    private var isAsked = false
    func look(_ f: @escaping () -> Void) {
      _apxLock.lock(); defer { _apxLock.unlock() }
      if isAsked { return }
      isAsked = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { _apxLock.lock(); self.isAsked = false; _apxLock.unlock(); f() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: f)
    }
  }
  static func same(_ a: _ApxObserver, _ b: _ApxObserver) -> Bool { a === b }
  /// The one in the slot, if it is for this object.
  static func attach<O: ObservableObject>(_ o: O, _ n: _ApxNode, _ slot: Int) {
    if let was = n.slots[slot] as? _ApxObserver, was.object === o { return }
    n.slots[slot] = _ApxObserver(o, n)
  }
}

@frozen @propertyWrapper public struct ObservedObject<ObjectType: ObservableObject>: DynamicProperty {
  @dynamicMemberLookup @frozen public struct Wrapper {
    let root: ObjectType
    public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>) -> Binding<Subject> {
      Binding(location: _ApxObjectLocation(root, keyPath), value: root[keyPath: keyPath])
    }
  }
  @usableFromInline var _unused = 0                                            // LAYOUT: a word that is no reference, then the object
  public var wrappedValue: ObjectType
  public init(wrappedValue: ObjectType) { self.wrappedValue = wrappedValue }
  @inlinable public init(initialValue: ObjectType) { self.init(wrappedValue: initialValue) }
  public var projectedValue: Wrapper { Wrapper(root: wrappedValue) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { _ApxObserver.attach(wrappedValue, o, slot) }
}

final class _ApxObjectBox<O: ObservableObject> {
  let object: O
  private var observer: _ApxObserver?
  init(_ o: O, _ n: _ApxNode) { object = o; observer = _ApxObserver(o, n) }
}
@frozen @propertyWrapper public struct StateObject<ObjectType: ObservableObject>: DynamicProperty {
  /// The probe shows a closure in the first case, and that there is a second. What an app would keep of the second when it copies one is
  /// not known, so there never is one: the object, once it is made, comes out of a closure too.
  @frozen @usableFromInline enum Storage { case initially(() -> ObjectType), never(AnyObject) }
  @usableFromInline var _storage: Storage
  @inlinable public init(wrappedValue thunk: @autoclosure @escaping () -> ObjectType) { _storage = .initially(thunk) }
  private var make: () -> ObjectType { if case .initially(let f) = _storage { return f }; fatalError("a StateObject of another kind") }
  public var wrappedValue: ObjectType {
    _apxStateObjectIsKept = false
    let o = make()
    if !_apxStateObjectIsKept && _apxIsMain() { _apxGap("a StateObject<\(ObjectType.self)> that is read outside of a view's body: it makes a new object each time") }
    return o
  }
  public var projectedValue: ObservedObject<ObjectType>.Wrapper { ObservedObject.Wrapper(root: wrappedValue) }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxObjectBox<ObjectType> ?? _ApxObjectBox(make(), o)
    o.slots[slot] = b
    _storage = .initially { _apxStateObjectIsKept = true; return b.object }
  }
}
/// Set by the closure of a StateObject that has its object.
nonisolated(unsafe) private var _apxStateObjectIsKept = false

@frozen @propertyWrapper public struct EnvironmentObject<ObjectType: ObservableObject>: DynamicProperty {
  @dynamicMemberLookup @frozen public struct Wrapper {
    let root: ObjectType
    public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>) -> Binding<Subject> {
      Binding(location: _ApxObjectLocation(root, keyPath), value: root[keyPath: keyPath])
    }
  }
  @usableFromInline var _store: ObjectType?                                    // LAYOUT: the object, then a word that is no reference
  @usableFromInline var _unused = 0
  public init() { _store = nil }
  @inlinable public var wrappedValue: ObjectType { guard let o = _store else { error() }; return o }
  public var projectedValue: Wrapper { Wrapper(root: wrappedValue) }
  @usableFromInline func error() -> Never {
    fatalError("No ObservableObject of type \(ObjectType.self) found. A View.environmentObject(_:) for \(ObjectType.self) may be missing as an ancestor of this view.")
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    _store = o.context.environment[object: _ApxObjectKey<ObjectType>()]
    if let s = _store { _ApxObserver.attach(s, o, slot) }
  }
}

func _apxSubscribe<O: ObservableObject>(_ o: O, _ f: @escaping () -> Void) -> AnyObject { o.objectWillChange.sink { _ in f() } }

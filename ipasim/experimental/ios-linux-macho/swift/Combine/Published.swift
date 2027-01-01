// @Published. The compiler calls the static subscript for a property of a class: `_enclosingInstance` is the object, `storage` leads to the
// Published in it.

@propertyWrapper public struct Published<Value> {
  /// Made at once, so that nothing in the object changes later, whatever thread asks for `$property` or for objectWillChange.
  private var storage: PublishedStorage<Value>

  public init(initialValue: Value) { storage = PublishedStorage(initialValue) }
  public init(wrappedValue: Value) { storage = PublishedStorage(wrappedValue) }

  /// What `$property` is: the value now, and then each new one just before the property has it.
  public struct Publisher: Combine.Publisher {
    public typealias Output = Value
    public typealias Failure = Never
    fileprivate let storage: PublishedStorage<Value>
    public func receive<S>(subscriber: S) where Value == S.Input, S: Subscriber, S.Failure == Never { storage.core.subscribe(subscriber) }
  }
  public var projectedValue: Publisher {
    mutating get { Publisher(storage: storage) }
    set {
      let old = storage
      storage = newValue.storage
      if old !== storage, let change = old.willChange { storage.willChange = change }
    }
  }

  @available(*, unavailable, message: "@Published is for properties of classes") public var wrappedValue: Value {
    get { fatalError("@Published is for properties of classes") }
    set { fatalError("@Published is for properties of classes") }
  }
  public static subscript<EnclosingSelf: AnyObject>(
    _enclosingInstance object: EnclosingSelf, wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
    storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Published<Value>>
  ) -> Value {
    get { object[keyPath: storageKeyPath].storage.value }
    set { object[keyPath: storageKeyPath].storage.set(newValue) }
  }
}

final class PublishedStorage<Value> {
  let core: SubjectCore<Value, Never>
  private let lock = Lock()
  private var current: Value
  private var change: ObservableObjectPublisher?
  private var assigning: [Subscription] = []

  init(_ value: Value) {
    current = value
    core = SubjectCore("PublishedSubject", keeping: value)
  }
  deinit {
    for subscription in assigning { subscription.cancel() }
    lock.deallocate()
  }
  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  var value: Value { locked { current } }
  /// The publisher of the object that this is in, which is to be told of each change.
  var willChange: ObservableObjectPublisher? {
    get { locked { change } }
    set { locked { change = newValue } }
  }
  /// As a `willSet` does it: everybody hears of the value while the property still has the old one, which is why one that is set by a
  /// subscriber meanwhile is lost.
  func set(_ value: Value) {
    willChange?.send()
    core.send(value, keep: true)
    let old = locked { () -> Value in
      defer { current = value }
      return current
    }
    withExtendedLifetime(old) {}
  }

  /// For assign(to:): ends with this object. The subscriber does not keep it.
  func follow<P: Publisher>(_ publisher: P) where P.Output == Value, P.Failure == Never {
    publisher.subscribe(
      Leg<Value, Never>(
        "PublishedSubscriber",
        subscription: { [weak self] subscription in
          guard let self else { return subscription.cancel() }
          self.locked { self.assigning.append(subscription) }
          subscription.request(.unlimited)
        },
        value: { [weak self] value in
          self?.set(value)
          return .none
        },
        completion: { _ in }))
  }
}

extension Publisher where Failure == Never {
  public func assign(to published: inout Published<Output>.Publisher) { published.storage.follow(self) }
}

// MARK: - ObservableObject

public protocol ObservableObject: AnyObject {
  associatedtype ObjectWillChangePublisher: Publisher = ObservableObjectPublisher where ObjectWillChangePublisher.Failure == Never
  var objectWillChange: ObjectWillChangePublisher { get }
}

/// Says that an object is about to change.
public final class ObservableObjectPublisher: Publisher {
  public typealias Output = Void
  public typealias Failure = Never
  private let core = SubjectCore<Void, Never>("ObservableObjectPublisher")
  public init() {}
  public func receive<S>(subscriber: S) where S: Subscriber, S.Failure == Never, S.Input == Void { core.subscribe(subscriber) }
  public func send() { core.send(()) }
}

/// A property wrapper that tells the ObservableObject it is in of its changes. Published does; the runner's other modules may have more.
public protocol _ApxObservableProperty {
  /// Remembers whom to tell, unless it has somebody, and returns whom it tells then.
  static func _apxObserve(_ property: UnsafeMutableRawPointer, _ publisher: ObservableObjectPublisher?) -> ObservableObjectPublisher?
}
extension Published: _ApxObservableProperty {
  public static func _apxObserve(_ property: UnsafeMutableRawPointer, _ publisher: ObservableObjectPublisher?) -> ObservableObjectPublisher? {
    property.assumingMemoryBound(to: Published<Value>.self).pointee.storage.observe(publisher)
  }
}
extension PublishedStorage {
  fileprivate func observe(_ publisher: ObservableObjectPublisher?) -> ObservableObjectPublisher? {
    locked {
      if change == nil { change = publisher }
      return change
    }
  }
}

extension ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
  /// One for each object, which the @Published properties of the object know from then on.
  public var objectWillChange: ObservableObjectPublisher {
    let properties = observableProperties(of: type(of: self))
    guard let first = properties.first else { return ObjectPublishers.shared.publisher(of: self) }
    let object = Unmanaged.passUnretained(self).toOpaque()
    return withExtendedLifetime(self) {
      // The first property decides, also between two threads that ask at once. The others may have been replaced through `$`.
      let publisher = first.type._apxObserve(object + first.offset, nil) ?? first.type._apxObserve(object + first.offset, ObservableObjectPublisher())!
      for property in properties.dropFirst() { _ = property.type._apxObserve(object + property.offset, publisher) }
      return publisher
    }
  }
}

/// The publishers of objects without a @Published property, which send for themselves.
private final class ObjectPublishers: @unchecked Sendable {
  static let shared = ObjectPublishers()
  private struct Entry { weak var object: AnyObject?; let publisher: ObservableObjectPublisher }
  private let lock = Lock()
  private var entries: [ObjectIdentifier: Entry] = [:]
  private var limit = 64

  func publisher(of object: AnyObject) -> ObservableObjectPublisher {
    lock.lock()
    defer { lock.unlock() }
    let key = ObjectIdentifier(object)
    if let entry = entries[key], entry.object != nil { return entry.publisher }  // else another object was at this address
    if entries.count >= limit {
      entries = entries.filter { $0.value.object != nil }
      limit = max(64, entries.count * 2)
    }
    let publisher = ObservableObjectPublisher()
    entries[key] = Entry(object: object, publisher: publisher)
    return publisher
  }
}

// MARK: - Finding the properties

// The functions of the Swift runtime behind Mirror, which look at a type and not at its values: a Mirror would copy each of them, and
// ask the object what it wants to show.
private struct FieldMetadata {
  var name: UnsafePointer<CChar>?
  var free: (@convention(c) (UnsafePointer<CChar>?) -> Void)?
  var isStrong = false
  var isVar = false
}
@_silgen_name("swift_reflectionMirror_recursiveCount") private func fieldCount(_: Any.Type) -> Int
@_silgen_name("swift_reflectionMirror_recursiveChildMetadata") private func field(
  _: Any.Type, index: Int, fieldMetadata: UnsafeMutablePointer<FieldMetadata>
) -> Any.Type
@_silgen_name("swift_reflectionMirror_recursiveChildOffset") private func fieldOffset(_: Any.Type, index: Int) -> Int

private typealias Property = (type: _ApxObservableProperty.Type, offset: Int)
private let propertiesLock = Lock()
nonisolated(unsafe) private var knownProperties: [ObjectIdentifier: [Property]] = [:]

/// Those of the class and of the classes that it inherits from.
private func observableProperties(of type: AnyClass) -> [Property] {
  let key = ObjectIdentifier(type)
  propertiesLock.lock()
  let known = knownProperties[key]
  propertiesLock.unlock()
  if let known { return known }
  var found: [Property] = []
  for index in 0..<fieldCount(type) {
    var metadata = FieldMetadata()
    let fieldType = field(type, index: index, fieldMetadata: &metadata)
    metadata.free?(metadata.name)
    if metadata.isStrong, let property = fieldType as? _ApxObservableProperty.Type { found.append((property, fieldOffset(type, index: index))) }
  }
  propertiesLock.lock()
  knownProperties[key] = found
  propertiesLock.unlock()
  return found
}

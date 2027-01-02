// What a subscriber says and hears, and the subscribers that Combine brings.

public enum Subscribers {
  /// How many more values a subscriber takes: a number, or no end of them.
  @frozen public struct Demand: Equatable, Comparable, Hashable, Codable, CustomStringConvertible, Sendable {
    @usableFromInline let rawValue: UInt  // LAYOUT: probed, one word. Above Int.max: unlimited.

    @usableFromInline init(rawValue: UInt) { self.rawValue = rawValue }
    private init(clamping value: Int) { rawValue = UInt(Swift.max(value, 0)) }

    public static let unlimited = Demand(rawValue: UInt(Int.max) + 1)
    public static let none = Demand(rawValue: 0)
    public static func max(_ value: Int) -> Demand {
      precondition(value >= 0, "A demand cannot be negative")
      return Demand(rawValue: UInt(value))
    }
    public var max: Int? { Int(exactly: rawValue) }
    public var description: String { max.map { "max(\($0))" } ?? "unlimited" }

    private func with(_ other: Int?, _ operation: (Int, Int) -> (partialValue: Int, overflow: Bool)) -> Demand {
      guard let a = max, let b = other else { return .unlimited }
      let (value, overflow) = operation(a, b)
      return overflow ? .unlimited : Demand(clamping: value)
    }
    public static func + (lhs: Demand, rhs: Demand) -> Demand { lhs.with(rhs.max) { $0.addingReportingOverflow($1) } }
    public static func + (lhs: Demand, rhs: Int) -> Demand { lhs.with(rhs) { $0.addingReportingOverflow($1) } }
    public static func * (lhs: Demand, rhs: Int) -> Demand { lhs.with(rhs) { $0.multipliedReportingOverflow(by: $1) } }
    public static func - (lhs: Demand, rhs: Demand) -> Demand {
      if lhs != .unlimited, rhs == .unlimited { return .none }
      return lhs.with(rhs.max ?? 0) { $0.subtractingReportingOverflow($1) }
    }
    public static func - (lhs: Demand, rhs: Int) -> Demand { lhs.with(rhs) { $0.subtractingReportingOverflow($1) } }
    public static func += (lhs: inout Demand, rhs: Demand) { lhs = lhs + rhs }
    public static func += (lhs: inout Demand, rhs: Int) { lhs = lhs + rhs }
    public static func *= (lhs: inout Demand, rhs: Int) { lhs = lhs * rhs }
    public static func -= (lhs: inout Demand, rhs: Demand) { lhs = lhs - rhs }
    public static func -= (lhs: inout Demand, rhs: Int) { lhs = lhs - rhs }

    public static func == (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue == rhs.rawValue }
    public static func < (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue < rhs.rawValue }
    public static func <= (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue <= rhs.rawValue }
    public static func > (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue > rhs.rawValue }
    public static func >= (lhs: Demand, rhs: Demand) -> Bool { lhs.rawValue >= rhs.rawValue }

    // Unlimited is equal to no number and above each.
    public static func == (lhs: Demand, rhs: Int) -> Bool { lhs.max == rhs }
    public static func != (lhs: Demand, rhs: Int) -> Bool { lhs.max != rhs }
    public static func < (lhs: Demand, rhs: Int) -> Bool { lhs.max.map { $0 < rhs } ?? false }
    public static func <= (lhs: Demand, rhs: Int) -> Bool { lhs.max.map { $0 <= rhs } ?? false }
    public static func > (lhs: Demand, rhs: Int) -> Bool { lhs.max.map { $0 > rhs } ?? true }
    public static func >= (lhs: Demand, rhs: Int) -> Bool { lhs.max.map { $0 >= rhs } ?? true }
    public static func == (lhs: Int, rhs: Demand) -> Bool { rhs == lhs }
    public static func != (lhs: Int, rhs: Demand) -> Bool { rhs != lhs }
    public static func < (lhs: Int, rhs: Demand) -> Bool { rhs > lhs }
    public static func <= (lhs: Int, rhs: Demand) -> Bool { rhs >= lhs }
    public static func > (lhs: Int, rhs: Demand) -> Bool { rhs < lhs }
    public static func >= (lhs: Int, rhs: Demand) -> Bool { rhs <= lhs }

    public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(UInt.self) }
    public func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      try container.encode(rawValue)
    }
  }

  /// The end of a stream.
  @frozen public enum Completion<Failure> where Failure: Error {
    case finished
    case failure(Failure)
  }
}

extension Subscribers.Completion: Sendable {}
extension Subscribers.Completion: Equatable where Failure: Equatable {
  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.finished, .finished): true
    case (.failure(let x), .failure(let y)): x == y
    default: false
    }
  }
}
extension Subscribers.Completion: Hashable where Failure: Hashable {
  public func hash(into hasher: inout Hasher) {
    switch self {
    case .finished: hasher.combine(0)
    case .failure(let error): hasher.combine(1); hasher.combine(error)
    }
  }
}
private enum CompletionKeys: String, CodingKey { case success, error }
extension Subscribers.Completion: Encodable where Failure: Encodable {
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CompletionKeys.self)
    switch self {
    case .finished: try container.encode(true, forKey: .success)
    case .failure(let error):
      try container.encode(false, forKey: .success)
      try container.encode(error, forKey: .error)
    }
  }
}
extension Subscribers.Completion: Decodable where Failure: Decodable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CompletionKeys.self)
    self = try container.decode(Bool.self, forKey: .success) ? .finished : .failure(container.decode(Failure.self, forKey: .error))
  }
}
extension Subscribers.Completion {
  func mapError<E: Error>(_ transform: (Failure) -> E) -> Subscribers.Completion<E> {
    switch self {
    case .finished: .finished
    case .failure(let error): .failure(transform(error))
    }
  }
}

// MARK: - AnyCancellable

/// Runs an action once: when it is told to, or when the last reference to it goes.
public final class AnyCancellable: Cancellable, Hashable {
  private let lock = Lock()
  private var action: (() -> Void)?

  public init(_ cancel: @escaping () -> Void) { action = cancel }
  public init<C>(_ canceller: C) where C: Cancellable {
    action = { canceller.cancel() }
  }
  deinit {
    action?()
    lock.deallocate()
  }

  public func cancel() {
    lock.lock()
    let run = action
    action = nil
    lock.unlock()
    run?()
  }

  public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool { lhs === rhs }
  public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

  public func store<C>(in collection: inout C) where C: RangeReplaceableCollection, C.Element == AnyCancellable { collection.append(self) }
  public func store(in set: inout Set<AnyCancellable>) { set.insert(self) }
}

// MARK: - Sink and Assign

/// The part that all of our subscribers have: the subscription, which comes once and goes once.
struct Upstream {
  private enum State { case waiting, active(Subscription), done }
  private var state = State.waiting

  /// False if there was one already, or it is over: then the new one is to be cancelled.
  mutating func start(_ subscription: Subscription) -> Bool {
    guard case .waiting = state else { return false }
    state = .active(subscription)
    return true
  }
  /// The end: the subscription, if there was one.
  mutating func stop() -> Subscription? {
    defer { state = .done }
    return subscription
  }
  var subscription: Subscription? {
    if case .active(let subscription) = state { subscription } else { nil }
  }
  var isDone: Bool {
    if case .done = state { true } else { false }
  }
}

extension Subscribers {
  public final class Sink<Input, Failure>: Subscriber, Cancellable, CustomStringConvertible, CustomReflectable, CustomPlaygroundDisplayConvertible where Failure: Error {
    private let lock = Lock()
    private var upstream = Upstream()
    private var value: (Input) -> Void
    private var completion: (Completion<Failure>) -> Void
    public var receiveValue: (Input) -> Void { locked { value } }
    public var receiveCompletion: (Completion<Failure>) -> Void { locked { completion } }

    public init(receiveCompletion: @escaping (Completion<Failure>) -> Void, receiveValue: @escaping (Input) -> Void) {
      (completion, value) = (receiveCompletion, receiveValue)
    }
    deinit { lock.deallocate() }

    private func locked<T>(_ body: () -> T) -> T {
      lock.lock()
      defer { lock.unlock() }
      return body()
    }
    /// Lets go of what the closures hold, after the lock is free: that may run code of the app.
    private func end() -> (Subscription?, (Completion<Failure>) -> Void) {
      let (subscription, last, old) = locked { () -> (Subscription?, (Completion<Failure>) -> Void, (Input) -> Void) in
        defer { (value, completion) = ({ _ in }, { _ in }) }
        return (upstream.stop(), completion, value)
      }
      withExtendedLifetime(old) {}
      return (subscription, last)
    }

    public func receive(subscription: Subscription) {
      if locked({ upstream.start(subscription) }) { subscription.request(.unlimited) } else { subscription.cancel() }
    }
    public func receive(_ value: Input) -> Demand {
      receiveValue(value)
      return .none
    }
    public func receive(completion: Completion<Failure>) { end().1(completion) }
    public func cancel() { end().0?.cancel() }
    public var description: String { "Sink" }
    public var customMirror: Mirror { Mirror(self, children: []) }
    public var playgroundDescription: Any { description }
  }

  /// Writes each value to a property. It keeps the object until the end of the stream.
  public final class Assign<Root, Input>: Subscriber, Cancellable, CustomStringConvertible, CustomReflectable, CustomPlaygroundDisplayConvertible {
    public typealias Failure = Never
    private let lock = Lock()
    private var upstream = Upstream()
    private var root: Root?
    public var object: Root? { locked { root } }
    public let keyPath: ReferenceWritableKeyPath<Root, Input>

    public init(object: Root, keyPath: ReferenceWritableKeyPath<Root, Input>) {
      root = object
      self.keyPath = keyPath
    }
    deinit { lock.deallocate() }

    private func locked<T>(_ body: () -> T) -> T {
      lock.lock()
      defer { lock.unlock() }
      return body()
    }
    private func end() -> Subscription? {
      let (subscription, old) = locked { () -> (Subscription?, Root?) in
        defer { root = nil }
        return (upstream.stop(), root)
      }
      withExtendedLifetime(old) {}
      return subscription
    }

    public func receive(subscription: Subscription) {
      if locked({ upstream.start(subscription) }) { subscription.request(.unlimited) } else { subscription.cancel() }
    }
    public func receive(_ value: Input) -> Demand {
      if let object { object[keyPath: keyPath] = value }
      return .none
    }
    public func receive(completion: Completion<Never>) { _ = end() }
    public func cancel() { end()?.cancel() }
    public var description: String { "Assign" }
    public var customMirror: Mirror { Mirror(self, children: ["object": object as Any, "keyPath": keyPath]) }
    public var playgroundDescription: Any { description }
  }
}

extension Publisher {
  public func sink(
    receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void, receiveValue: @escaping (Output) -> Void
  ) -> AnyCancellable {
    let sink = Subscribers.Sink<Output, Failure>(receiveCompletion: receiveCompletion, receiveValue: receiveValue)
    subscribe(sink)
    return AnyCancellable(sink)
  }
}
extension Publisher where Failure == Never {
  public func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
    let sink = Subscribers.Sink<Output, Never>(receiveCompletion: { _ in }, receiveValue: receiveValue)
    subscribe(sink)
    return AnyCancellable(sink)
  }
  public func assign<Root>(to keyPath: ReferenceWritableKeyPath<Root, Output>, on object: Root) -> AnyCancellable {
    let assign = Subscribers.Assign(object: object, keyPath: keyPath)
    subscribe(assign)
    return AnyCancellable(assign)
  }
}

// MARK: - AnySubscriber

/// A subscriber of any kind, or one made of three closures.
@frozen public struct AnySubscriber<Input, Failure>: Subscriber, CustomStringConvertible, CustomReflectable, CustomPlaygroundDisplayConvertible
where Failure: Error {
  @usableFromInline let box: AnySubscriberBox<Input, Failure>  // LAYOUT: apps ask the library for it
  public let combineIdentifier: CombineIdentifier  // LAYOUT: apps ask the library for it

  public init<S>(_ s: S) where S: Subscriber, Input == S.Input, Failure == S.Failure {
    if let any = s as? AnySubscriber<Input, Failure> {
      self = any
    } else {
      box = SubscriberBox(s)
      combineIdentifier = s.combineIdentifier
    }
  }
  public init<S>(_ s: S) where S: Subject, Input == S.Output, Failure == S.Failure { self.init(SubjectSubscriber(s)) }
  public init(
    receiveSubscription: ((Subscription) -> Void)? = nil, receiveValue: ((Input) -> Subscribers.Demand)? = nil,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil
  ) {
    box = ClosureBox(receiveSubscription, receiveValue, receiveCompletion)
    combineIdentifier = CombineIdentifier()
  }

  public func receive(subscription: Subscription) { box.receive(subscription: subscription) }
  public func receive(_ value: Input) -> Subscribers.Demand { box.receive(value) }
  public func receive(completion: Subscribers.Completion<Failure>) { box.receive(completion: completion) }
  public var description: String { box.description }
  public var customMirror: Mirror { box.customMirror }
  public var playgroundDescription: Any { box.playgroundDescription }
}

@usableFromInline class AnySubscriberBox<Input, Failure: Error> {
  @usableFromInline init() {}
  @usableFromInline func receive(subscription: Subscription) {}
  @usableFromInline func receive(_ value: Input) -> Subscribers.Demand { .none }
  @usableFromInline func receive(completion: Subscribers.Completion<Failure>) {}
  @usableFromInline var description: String { "AnySubscriber" }
  @usableFromInline var customMirror: Mirror { Mirror(self, children: []) }
  @usableFromInline var playgroundDescription: Any { description }
}
private final class SubscriberBox<S: Subscriber>: AnySubscriberBox<S.Input, S.Failure> {
  let base: S
  init(_ base: S) {
    self.base = base
    super.init()
  }
  override func receive(subscription: Subscription) { base.receive(subscription: subscription) }
  override func receive(_ value: S.Input) -> Subscribers.Demand { base.receive(value) }
  override func receive(completion: Subscribers.Completion<S.Failure>) { base.receive(completion: completion) }
  override var description: String { (base as? CustomStringConvertible)?.description ?? "AnySubscriber" }
  override var customMirror: Mirror { (base as? CustomReflectable)?.customMirror ?? Mirror(self, children: []) }
  override var playgroundDescription: Any { (base as? CustomPlaygroundDisplayConvertible)?.playgroundDescription ?? description }
}
private final class ClosureBox<Input, Failure: Error>: AnySubscriberBox<Input, Failure> {
  let subscription: ((Subscription) -> Void)?, value: ((Input) -> Subscribers.Demand)?, completion: ((Subscribers.Completion<Failure>) -> Void)?
  init(
    _ subscription: ((Subscription) -> Void)?, _ value: ((Input) -> Subscribers.Demand)?, _ completion: ((Subscribers.Completion<Failure>) -> Void)?
  ) {
    (self.subscription, self.value, self.completion) = (subscription, value, completion)
    super.init()
  }
  override func receive(subscription: Subscription) { self.subscription?(subscription) }
  override func receive(_ value: Input) -> Subscribers.Demand { self.value?(value) ?? .none }
  override func receive(completion: Subscribers.Completion<Failure>) { self.completion?(completion) }
  override var description: String { "Anonymous AnySubscriber" }
}

// MARK: - Subscriptions

public enum Subscriptions {
  public static var empty: Subscription { EmptySubscription.shared }
}
final class EmptySubscription: Subscription, CustomStringConvertible, Sendable {
  static let shared = EmptySubscription()
  func request(_ demand: Subscribers.Demand) {}
  func cancel() {}
  var description: String { "Empty" }
}

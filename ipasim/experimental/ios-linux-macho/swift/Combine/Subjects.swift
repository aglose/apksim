// PassthroughSubject, CurrentValueSubject, and what they share with Published and ObservableObject.

/// The subscriptions of a subject in the order in which they came.
struct Listeners<Output, Failure: Error> {
  typealias Listener = Pipe<Output, Failure>
  private(set) var slots: [Listener?] = []
  private var places: [ObjectIdentifier: Int] = [:]  // only when there are many: it makes leaving quick
  private var gaps = 0

  mutating func add(_ listener: Listener) {
    slots.append(listener)
    if !places.isEmpty { places[ObjectIdentifier(listener)] = slots.count - 1 } else if slots.count > 32 { count() }
  }
  mutating func remove(_ listener: Listener) {
    guard let place = places.isEmpty ? slots.firstIndex(where: { $0 === listener }) : places[ObjectIdentifier(listener)] else { return }
    slots[place] = nil
    gaps += 1
    places[ObjectIdentifier(listener)] = nil
    if gaps == slots.count {
      self = Listeners()
    } else if gaps > 8, gaps * 2 > slots.count {
      slots.removeAll { $0 == nil }
      gaps = 0
      count()
    }
  }
  private mutating func count() {
    places = [:]
    guard slots.count > 32 else { return }
    for (place, listener) in slots.enumerated() { if let listener { places[ObjectIdentifier(listener)] = place } }
  }
}

final class SubjectCore<Output, Failure: Error> {
  private let lock = Lock()
  private var listeners = Listeners<Output, Failure>()
  private var completion: Subscribers.Completion<Failure>?
  private var upstream: [Subscription] = []
  private var isWanted: Bool
  private var current: Output?
  let name: String

  /// With a value it keeps the last one, for those that come later or could not take it.
  init(_ name: String, keeping value: Output? = nil) {
    self.name = name
    current = value
    isWanted = value != nil
  }
  deinit {
    for subscription in upstream { subscription.cancel() }
    lock.deallocate()
  }

  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }
  var latest: Output { locked { current! } }
  var isFinished: Bool { locked { completion != nil } }

  func send(_ value: Output, keep: Bool = false) {
    var old: Output?
    lock.lock()
    guard completion == nil else { return lock.unlock() }
    if keep { (old, current) = (current, value) }
    // While the lock is held, so that all hear the values in the same order, and the last one is the one that is kept.
    let listeners = listeners.slots
    for listener in listeners { listener?.offer(value) }
    lock.unlock()
    withExtendedLifetime(old) {}
    for listener in listeners { listener?.deliver() }
  }
  func send(completion: Subscribers.Completion<Failure>) {
    lock.lock()
    guard self.completion == nil else { return lock.unlock() }
    self.completion = completion
    let (listeners, above) = (self.listeners.slots, upstream)
    self.listeners = Listeners()
    upstream = []
    for listener in listeners { listener?.offer(completion: completion) }
    lock.unlock()
    withExtendedLifetime(above) {}
    for listener in listeners { listener?.deliver() }
  }
  func send(subscription: Subscription) {
    let wanted = locked { () -> Bool in
      upstream.append(subscription)
      return isWanted
    }
    if wanted { subscription.request(.unlimited) }
  }

  func subscribe<S: Subscriber>(_ subscriber: S) where S.Input == Output, S.Failure == Failure {
    let subscription = SubjectSubscription(self, subscriber, keeps: locked { current != nil })
    lock.lock()
    if let completion {
      lock.unlock()
      subscriber.receive(subscription: Subscriptions.empty)
      return subscriber.receive(completion: completion)
    }
    listeners.add(subscription)
    lock.unlock()
    subscription.start()
  }
  fileprivate func remove(_ listener: Pipe<Output, Failure>) { locked { listeners.remove(listener) } }
  /// Somebody takes values: now those above are to send theirs.
  fileprivate func want() {
    let new = locked { () -> [Subscription] in
      defer { isWanted = true }
      return isWanted ? [] : upstream
    }
    for subscription in new { subscription.request(.unlimited) }
  }
  fileprivate func withLatest(_ body: (Output) -> Void) {
    locked { if let current { body(current) } }
  }
}

private final class SubjectSubscription<Downstream: Subscriber>: Hub<Downstream> {
  private let core: SubjectCore<Downstream.Input, Downstream.Failure>
  /// The value that is kept has not been delivered, or a newer one was sent when nothing was wanted.
  private var isBehind: Bool
  private let keeps: Bool
  private var hasAsked = false

  init(_ core: SubjectCore<Downstream.Input, Downstream.Failure>, _ downstream: Downstream, keeps: Bool) {
    (self.core, self.keeps, isBehind) = (core, keeps, keeps)
    super.init(downstream, core.name)
  }
  // The order of the locks is the subject's first, then this one's.
  override func offer(_ value: Downstream.Input) {
    lock()
    let isTaken = demand > 0
    if isTaken { push(value) }
    isBehind = keeps && !isTaken  // another thread may be in asked(_:), and is not to tell this one again
    unlock()
  }
  override func offer(completion: Subscribers.Completion<Downstream.Failure>) {
    lock()
    push(completion: completion)
    unlock()
  }
  override func asked(_ demand: Subscribers.Demand) {
    let (first, behind) = (!hasAsked, isBehind)
    hasAsked = true
    unlock()
    if first { core.want() }
    guard behind else { return }
    core.withLatest { value in
      lock()
      if isBehind, self.demand > 0 {
        isBehind = false
        push(value)
      }
      unlock()
    }
    deliver()
  }
  override func ended() {
    unlock()
    core.remove(self)
  }
}

// MARK: - The two subjects

/// Hands on what it is given to those who want it now.
public final class PassthroughSubject<Output, Failure>: Subject where Failure: Error {
  private let core = SubjectCore<Output, Failure>("PassthroughSubject")
  public init() {}
  public func receive<S>(subscriber: S) where S: Subscriber, Failure == S.Failure, Output == S.Input { core.subscribe(subscriber) }
  public func send(_ input: Output) { core.send(input) }
  public func send(completion: Subscribers.Completion<Failure>) { core.send(completion: completion) }
  public func send(subscription: Subscription) { core.send(subscription: subscription) }
}

/// Has a value, which each subscriber gets first.
public final class CurrentValueSubject<Output, Failure>: Subject where Failure: Error {
  private let core: SubjectCore<Output, Failure>
  public init(_ value: Output) { core = SubjectCore("CurrentValueSubject", keeping: value) }
  public var value: Output {
    get { core.latest }
    set { send(newValue) }
  }
  public func receive<S>(subscriber: S) where S: Subscriber, Failure == S.Failure, Output == S.Input { core.subscribe(subscriber) }
  public func send(_ input: Output) { core.send(input, keep: true) }
  public func send(completion: Subscribers.Completion<Failure>) { core.send(completion: completion) }
  public func send(subscription: Subscription) { core.send(subscription: subscription) }
}

// MARK: - Subscribing with a subject

/// Stands between a publisher and a subject: the subscriber of the one, the subscription of the other.
final class SubjectSubscriber<S: Subject>: Subscriber, Subscription, CustomStringConvertible {
  typealias Input = S.Output
  typealias Failure = S.Failure
  private let lock = Lock()
  private var upstream = Upstream()
  private var subject: S?
  let description = "Subject"

  init(_ subject: S) { self.subject = subject }
  deinit { lock.deallocate() }

  private var both: (Subscription?, S?) {
    lock.lock()
    defer { lock.unlock() }
    return (upstream.subscription, subject)
  }
  private func end() -> (Subscription?, S?) {
    lock.lock()
    defer { lock.unlock() }
    defer { subject = nil }
    return (upstream.stop(), subject)
  }
  func receive(subscription: Subscription) {
    lock.lock()
    let isFirst = upstream.start(subscription)
    lock.unlock()
    if isFirst { both.1?.send(subscription: self) } else { subscription.cancel() }
  }
  func receive(_ input: Input) -> Subscribers.Demand {
    both.1?.send(input)
    return .none
  }
  func receive(completion: Subscribers.Completion<Failure>) { end().1?.send(completion: completion) }
  func request(_ demand: Subscribers.Demand) { both.0?.request(demand) }
  func cancel() { end().0?.cancel() }
}
extension Publisher {
  public func subscribe<S>(_ subject: S) -> AnyCancellable where S: Subject, Failure == S.Failure, Output == S.Output {
    let subscriber = SubjectSubscriber(subject)
    subscribe(subscriber)
    return AnyCancellable(subscriber)
  }
}

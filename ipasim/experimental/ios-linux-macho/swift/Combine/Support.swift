// What the publishers are made of.
//
// The rules everywhere: no code of an app runs while a lock is held; a subscriber hears one thing at a time, in order; it gets no
// more values than it asked for; after its cancel() or its completion it hears nothing and is let go.
#if canImport(Darwin)
import Darwin
typealias RawLock = os_unfair_lock
#else
import Glibc
typealias RawLock = pthread_mutex_t
#endif

/// A lock whose owner frees it in its `deinit`.
struct Lock: @unchecked Sendable {
  private let raw = UnsafeMutablePointer<RawLock>.allocate(capacity: 1)
  #if canImport(Darwin)
  init() { raw.initialize(to: os_unfair_lock()) }
  func lock() { os_unfair_lock_lock(raw) }
  func unlock() { os_unfair_lock_unlock(raw) }
  func deallocate() { raw.deallocate() }
  #else
  init() { pthread_mutex_init(raw, nil) }
  func lock() { pthread_mutex_lock(raw) }
  func unlock() { pthread_mutex_unlock(raw) }
  func deallocate() {
    pthread_mutex_destroy(raw)
    raw.deallocate()
  }
  #endif
}

/// Which thread this is; never 0.
var currentThread: UInt {
  #if canImport(Darwin)
  UInt(bitPattern: pthread_self())
  #else
  pthread_self()
  #endif
}

struct Queue<Element> {
  private var items: [Element] = []
  private var head = 0
  var isEmpty: Bool { head == items.count }
  var count: Int { items.count - head }
  mutating func append(_ item: Element) { items.append(item) }
  mutating func popFirst() -> Element? {
    guard head < items.count else { return nil }
    let item = items[head]
    head += 1
    if head == items.count {
      items.removeAll(keepingCapacity: items.capacity <= 64)
      head = 0
    } else if head >= 64, head * 2 >= items.count {  // so that a queue that never runs empty does not grow
      items.removeFirst(head)
      head = 0
    }
    return item
  }
  mutating func removeAll() { self = Queue() }
}

func abstract(_ name: StaticString = #function) -> Never { fatalError("\(name) has to be overridden") }

// MARK: - Stage

/// One subscription of an operator that has one publisher above it, whose calls it answers at once.
class Stage<Downstream: Subscriber, Input, Failure: Error>: Subscriber, Subscription, CustomStringConvertible {
  private enum State { case waiting(Downstream), active(Downstream, Subscription), done }
  private var state: State
  let lock = Lock()
  let name: String
  var description: String { name }

  init(_ downstream: Downstream, _ name: String) {
    state = .waiting(downstream)
    self.name = name
  }
  deinit { lock.deallocate() }

  func receive(subscription: Subscription) {
    lock.lock()
    guard case .waiting(let downstream) = state else {
      lock.unlock()
      return subscription.cancel()
    }
    state = .active(downstream, subscription)
    lock.unlock()
    downstream.receive(subscription: self)
  }
  func receive(_ input: Input) -> Subscribers.Demand { abstract() }
  func receive(completion: Subscribers.Completion<Failure>) { abstract() }

  func request(_ demand: Subscribers.Demand) { active?.1.request(demand) }
  func cancel() { end()?.1.cancel() }

  /// The two sides, unless it is over.
  var active: (Downstream, Subscription)? {
    lock.lock()
    defer { lock.unlock() }
    if case .active(let downstream, let subscription) = state { return (downstream, subscription) }
    return nil
  }
  /// Ends it: nobody is called from here any more. Returns the sides for the last calls, once.
  func end() -> (Downstream, Subscription)? {
    lock.lock()
    let old = state
    state = .done
    lock.unlock()
    if case .active(let downstream, let subscription) = old { return (downstream, subscription) }
    return nil
  }
  /// The operator itself has seen enough.
  func stop(_ completion: Subscribers.Completion<Downstream.Failure>, last: Downstream.Input? = nil) {
    guard let (downstream, subscription) = end() else { return }
    subscription.cancel()
    if let last { _ = downstream.receive(last) }
    downstream.receive(completion: completion)
  }
}

enum Step<Output> {
  case emit(Output), skip, finish
  /// A last value, and the end.
  case last(Output)
}

/// An operator that makes at most one value of each at once. What it throws is its failure.
final class Filtering<Downstream: Subscriber, Input, Failure: Error>: Stage<Downstream, Input, Failure> {
  private let step: (Input) throws -> Step<Downstream.Input>
  private let convert: (Failure) -> Downstream.Failure

  init(_ downstream: Downstream, _ name: String, convert: @escaping (Failure) -> Downstream.Failure, step: @escaping (Input) throws -> Step<Downstream.Input>) {
    (self.step, self.convert) = (step, convert)
    super.init(downstream, name)
  }
  override func receive(_ input: Input) -> Subscribers.Demand {
    guard let (downstream, _) = active else { return .none }
    do {
      switch try step(input) {
      case .emit(let output): return downstream.receive(output)
      case .skip: return .max(1)  // in place of this one
      case .finish: stop(.finished)
      case .last(let output): stop(.finished, last: output)
      }
    } catch {
      stop(.failure(error as! Downstream.Failure))
    }
    return .none
  }
  override func receive(completion: Subscribers.Completion<Failure>) { end()?.0.receive(completion: completion.mapError(convert)) }
}

/// An operator that has at most one value to say, when it has heard them all or enough of them. It takes values without end once
/// anything is wanted from it.
final class Reducing<Downstream: Subscriber, Input, Failure: Error>: Stage<Downstream, Input, Failure> {
  private let step: (Input) throws -> Bool
  private let result: () -> Downstream.Input?
  private let convert: (Failure) -> Downstream.Failure
  private var isWanted = false, isFinished = false

  /// `step` answers whether that was enough.
  init(
    _ downstream: Downstream, _ name: String, convert: @escaping (Failure) -> Downstream.Failure, step: @escaping (Input) throws -> Bool,
    result: @escaping () -> Downstream.Input?
  ) {
    (self.step, self.result, self.convert) = (step, result, convert)
    super.init(downstream, name)
  }
  override func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }  // UNDOCUMENTED: what a request for none does
    lock.lock()
    let (first, last) = (!isWanted, isFinished)
    isWanted = true
    lock.unlock()
    if last { finish() } else if first { super.request(.unlimited) }
  }
  private func finish() {
    guard let (downstream, _) = end() else { return }
    if let value = result() { _ = downstream.receive(value) }
    downstream.receive(completion: .finished)
  }
  override func receive(_ input: Input) -> Subscribers.Demand {
    guard active != nil else { return .none }
    do {
      if try step(input) { stop(.finished, last: result()) }
    } catch {
      stop(.failure(error as! Downstream.Failure))
    }
    return .none
  }
  override func receive(completion: Subscribers.Completion<Failure>) {
    if case .failure(let error) = completion {
      end()?.0.receive(completion: .failure(convert(error)))
      return
    }
    lock.lock()
    isFinished = true
    let go = isWanted
    lock.unlock()
    if go || result() == nil { finish() }
  }
}

/// What a closure keeps from one value to the next. The values come one at a time.
final class Box<Value> {
  var value: Value
  init(_ value: Value) { self.value = value }
}

// MARK: - Hub

/// A subscription to a subject. The subject knows no more of the subscriber than this.
class Pipe<Output, Failure: Error>: Subscription {
  /// Both take what is to be said, and say nothing yet.
  func offer(_ value: Output) { abstract() }
  func offer(completion: Subscribers.Completion<Failure>) { abstract() }
  /// Now, unless another thread is at it, which then does this too.
  func deliver() { abstract() }
  func request(_ demand: Subscribers.Demand) { abstract() }
  func cancel() { abstract() }
}

/// The subscription of an operator with several sides: more than one publisher, a scheduler, a buffer. Whoever comes with a value pushes it
/// while it holds the lock, so that the order is that of the lock, and flushes. One thread at a time delivers: a second one leaves its
/// values to the first and does not wait; a call from inside the subscriber is served at once.
class Hub<Downstream: Subscriber>: Pipe<Downstream.Input, Downstream.Failure>, CustomStringConvertible {
  private enum Event { case value(Downstream.Input), completion(Subscribers.Completion<Downstream.Failure>) }
  private let mutex = Lock()
  private var downstream: Downstream?
  private var events = Queue<Event>()
  private var owner: UInt = 0, depth = 0, isStarted = false, isTelling = false
  /// How many more values the subscriber takes. push(_:) counts down.
  final var demand = Subscribers.Demand.none
  let name: String
  var description: String { name }

  init(_ downstream: Downstream, _ name: String) {
    self.downstream = downstream
    self.name = name
  }
  deinit { mutex.deallocate() }

  final func lock() { mutex.lock() }
  final func unlock() { mutex.unlock() }
  /// With the lock held: is the subscriber being told a value by this very thread? What comes now comes from inside it.
  final var isInside: Bool { isTelling && owner == currentThread }
  /// With the lock held: is anybody listening?
  final var isOpen: Bool { downstream != nil }

  final func push(_ value: Downstream.Input) {
    guard isOpen else { return }
    if demand != .unlimited { demand -= 1 }
    events.append(.value(value))
  }
  /// Everything after this is ignored. The operator's own part of the end is `ended()`.
  final func push(completion: Subscribers.Completion<Downstream.Failure>) {
    guard isOpen else { return }
    events.append(.completion(completion))
  }

  /// Hands the subscription to the subscriber. What is pushed before that has happened waits for it.
  final func start() {
    mutex.lock()
    guard let downstream, !isStarted else { return mutex.unlock() }
    (owner, depth, isStarted) = (currentThread, 1, true)
    mutex.unlock()
    downstream.receive(subscription: self)
    mutex.lock()
    leave()
    started()
  }
  /// The subscriber has its subscription, and what was pushed meanwhile waits. Called with the lock held; has to give it back.
  func started() { flush() }
  /// started() for one that delivers on a scheduler: another thread than this one does it, though this one was in the way.
  final func deliver(_ schedule: (@escaping () -> Void) -> Void) {
    let isWaiting = !events.isEmpty
    mutex.unlock()
    if isWaiting { schedule(deliver) }
  }
  private func leave() {
    depth -= 1
    if depth == 0 { owner = 0 }
  }

  /// Gives the lock back when what was pushed is delivered.
  final func flush() {
    guard isStarted, !events.isEmpty, owner == 0 || owner == currentThread else { return mutex.unlock() }
    owner = currentThread
    depth += 1
    while let downstream, let event = events.popFirst() {
      switch event {
      case .value(let value):
        let wasTelling = isTelling
        isTelling = true
        mutex.unlock()
        let more = downstream.receive(value)
        mutex.lock()
        isTelling = wasTelling
        if more > 0, isOpen {
          demand += more
          asked(more)
          mutex.lock()
        }
      case .completion(let completion):
        let left = events
        self.downstream = nil
        events.removeAll()
        ended()
        withExtendedLifetime(left) {}
        downstream.receive(completion: completion)
        mutex.lock()
      }
    }
    leave()
    mutex.unlock()
  }

  final override func deliver() {
    mutex.lock()
    flush()
  }
  final override func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }  // UNDOCUMENTED: what a request for none does
    mutex.lock()
    guard isOpen else { return mutex.unlock() }
    self.demand += demand
    asked(demand)
  }
  final override func cancel() {
    mutex.lock()
    guard let old = downstream else { return mutex.unlock() }
    let left = events
    downstream = nil
    events.removeAll()
    ended()
    withExtendedLifetime((old, left)) {}
  }

  /// The subscriber takes that many more, which are in `demand` already. Called with the lock held; has to give it back.
  func asked(_ demand: Subscribers.Demand) { mutex.unlock() }
  /// The subscriber has gone or had its completion. Called with the lock held; has to give it back, and to cancel what is above.
  func ended() { mutex.unlock() }
}

/// A hub below one publisher, which gets the requests of the subscriber.
class Relay<Downstream: Subscriber, Input, Failure: Error>: Hub<Downstream>, Subscriber {
  final var upstream = Upstream()

  final func receive(subscription: Subscription) {
    lock()
    let isFirst = upstream.start(subscription)
    unlock()
    guard isFirst else { return subscription.cancel() }
    subscribed(to: subscription)
    start()
  }
  func subscribed(to subscription: Subscription) {}
  func receive(_ input: Input) -> Subscribers.Demand { abstract() }
  final func receive(completion: Subscribers.Completion<Failure>) {
    lock()
    guard isOpen, !upstream.isDone else { return unlock() }
    _ = upstream.stop()
    finished(completion)
  }
  /// The publisher above has ended. With the lock held; has to give it back.
  func finished(_ completion: Subscribers.Completion<Failure>) { abstract() }

  override func asked(_ demand: Subscribers.Demand) {
    let subscription = upstream.subscription
    unlock()
    subscription?.request(demand)
  }
  override func ended() {
    let subscription = upstream.stop()
    unlock()
    subscription?.cancel()
  }
}

/// A subscriber made of an operator's functions, for operators that have more than one publisher above them.
final class Leg<Input, Failure: Error>: Subscriber, CustomStringConvertible {
  private let onSubscription: (Subscription) -> Void
  private let onValue: (Input) -> Subscribers.Demand
  private let onCompletion: (Subscribers.Completion<Failure>) -> Void
  let description: String
  init(
    _ description: String, subscription: @escaping (Subscription) -> Void, value: @escaping (Input) -> Subscribers.Demand,
    completion: @escaping (Subscribers.Completion<Failure>) -> Void
  ) {
    (onSubscription, onValue, onCompletion, self.description) = (subscription, value, completion, description)
  }
  func receive(subscription: Subscription) { onSubscription(subscription) }
  func receive(_ input: Input) -> Subscribers.Demand { onValue(input) }
  func receive(completion: Subscribers.Completion<Failure>) { onCompletion(completion) }
}

/// The publishers above a hub, each with a number that is not used again. A part of the hub, used with the hub's lock held.
struct Sources {
  private var states: [Int: Upstream] = [:]
  private var next = 0
  var active: Int { states.count }

  init(_ count: Int = 0) { for _ in 0..<count { _ = add() } }
  mutating func add() -> Int {
    states[next] = Upstream()
    next += 1
    return next - 1
  }
  /// False: it came too late and is to be cancelled.
  mutating func start(_ index: Int, _ subscription: Subscription) -> Bool { states[index]?.start(subscription) ?? false }
  subscript(_ index: Int) -> Subscription? { states[index]?.subscription }
  func isDone(_ index: Int) -> Bool { states[index] == nil }
  /// It has finished, or is to be left: the subscription, if there is one.
  mutating func stop(_ index: Int) -> Subscription? {
    guard var state = states.removeValue(forKey: index) else { return nil }
    return state.stop()
  }
  /// Those that have come, in the order of their numbers.
  var entries: [(Int, Subscription)] {
    states.compactMap { index, state in state.subscription.map { (index, $0) } }.sorted { $0.0 < $1.0 }
  }
  var subscriptions: [Subscription] { entries.map(\.1) }
  mutating func stopAll() -> [Subscription] {
    defer { states = [:] }
    return subscriptions
  }
}

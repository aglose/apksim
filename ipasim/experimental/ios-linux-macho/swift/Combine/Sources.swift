// The publishers that have nothing above them.

/// One value, or some of a sequence, and then the end, as they are asked for.
final class Series<Downstream: Subscriber, Values: IteratorProtocol>: Subscription, CustomStringConvertible where Values.Element == Downstream.Input {
  private let lock = Lock()
  private var downstream: Downstream?
  private var values: Values
  /// Looked up before it is wanted: the subscriber hears of the end together with the last value.
  private var next: Values.Element?
  private var demand = Subscribers.Demand.none, isRunning = false
  private let completion: Subscribers.Completion<Downstream.Failure>
  private let name: () -> String
  var description: String { name() }

  private init(_ downstream: Downstream, _ values: Values, _ next: Values.Element, _ completion: Subscribers.Completion<Downstream.Failure>, _ name: @escaping () -> String) {
    (self.downstream, self.values, self.next, self.completion, self.name) = (downstream, values, next, completion, name)
  }
  deinit { lock.deallocate() }

  static func start(
    _ downstream: Downstream, _ values: Values, _ completion: Subscribers.Completion<Downstream.Failure> = .finished, _ name: @escaping () -> String
  ) {
    var values = values
    if let first = values.next() {
      downstream.receive(subscription: Series(downstream, values, first, completion, name))
    } else {
      downstream.receive(subscription: Subscriptions.empty)
      downstream.receive(completion: completion)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    lock.lock()
    self.demand += demand
    guard !isRunning, downstream != nil else { return lock.unlock() }
    // From here on `values` and `next` are this thread's own.
    isRunning = true
    while let downstream, self.demand > 0, let value = next {
      self.demand -= 1
      lock.unlock()
      next = values.next()
      let more = downstream.receive(value)
      lock.lock()
      self.demand += more
      if next == nil, let downstream = self.downstream {
        self.downstream = nil
        lock.unlock()
        downstream.receive(completion: completion)
        lock.lock()
      }
    }
    isRunning = false
    lock.unlock()
  }
  func cancel() {
    lock.lock()
    let old = downstream
    downstream = nil
    lock.unlock()
    withExtendedLifetime(old) {}
  }
}

public struct Just<Output>: Publisher {
  public typealias Failure = Never
  public let output: Output
  public init(_ output: Output) { self.output = output }
  public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Never {
    Series.start(subscriber, CollectionOfOne(output).makeIterator()) { "Just" }
  }
}
extension Just: Equatable where Output: Equatable {
  public static func == (lhs: Just<Output>, rhs: Just<Output>) -> Bool { lhs.output == rhs.output }
}

extension Optional {
  /// The value, if there is one, and the end.
  public struct Publisher: Combine.Publisher {
    public typealias Output = Wrapped
    public typealias Failure = Never
    public let output: Wrapped?
    public init(_ output: Output?) { self.output = output }
    public func receive<S>(subscriber: S) where Wrapped == S.Input, S: Subscriber, S.Failure == Never {
      Series.start(subscriber, (output.map { [$0] } ?? []).makeIterator()) { "Optional" }
    }
  }
  public var publisher: Publisher { Publisher(self) }
}
extension Optional.Publisher: Equatable where Wrapped: Equatable {
  public static func == (lhs: Optional<Wrapped>.Publisher, rhs: Optional<Wrapped>.Publisher) -> Bool { lhs.output == rhs.output }
}

extension Result {
  public struct Publisher: Combine.Publisher {
    public typealias Output = Success
    public let result: Result<Output, Failure>
    public init(_ result: Result<Output, Failure>) { self.result = result }
    public init(_ output: Output) { result = .success(output) }
    public init(_ failure: Failure) { result = .failure(failure) }
    public func receive<S>(subscriber: S) where Success == S.Input, Failure == S.Failure, S: Subscriber {
      switch result {
      case .success(let value): Series.start(subscriber, CollectionOfOne(value).makeIterator()) { "Once" }
      case .failure(let error): fail(subscriber, error)
      }
    }
  }
  public var publisher: Publisher { Publisher(self) }
}
extension Result.Publisher: Equatable where Success: Equatable, Failure: Equatable {
  public static func == (lhs: Result<Success, Failure>.Publisher, rhs: Result<Success, Failure>.Publisher) -> Bool { lhs.result == rhs.result }
}

func fail<S: Subscriber>(_ subscriber: S, _ error: S.Failure) {
  subscriber.receive(subscription: Subscriptions.empty)
  subscriber.receive(completion: .failure(error))
}

extension Publishers {
  public struct Sequence<Elements, Failure>: Publisher where Elements: Swift.Sequence, Failure: Error {
    public typealias Output = Elements.Element
    public let sequence: Elements
    public init(sequence: Elements) { self.sequence = sequence }
    public func receive<S>(subscriber: S) where Failure == S.Failure, S: Subscriber, Elements.Element == S.Input {
      Series.start(subscriber, sequence.makeIterator()) { [sequence] in "\(sequence)" }
    }
  }
}
extension Publishers.Sequence: Equatable where Elements: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.sequence == rhs.sequence }
}
extension Sequence {
  public var publisher: Publishers.Sequence<Self, Never> { Publishers.Sequence(sequence: self) }
}

public struct Empty<Output, Failure>: Publisher, Equatable where Failure: Error {
  public let completeImmediately: Bool
  public init(completeImmediately: Bool = true) { self.completeImmediately = completeImmediately }
  public init(completeImmediately: Bool = true, outputType: Output.Type, failureType: Failure.Type) { self.completeImmediately = completeImmediately }
  public func receive<S>(subscriber: S) where Output == S.Input, Failure == S.Failure, S: Subscriber {
    subscriber.receive(subscription: Subscriptions.empty)
    if completeImmediately { subscriber.receive(completion: .finished) }
  }
  public static func == (lhs: Empty<Output, Failure>, rhs: Empty<Output, Failure>) -> Bool { lhs.completeImmediately == rhs.completeImmediately }
}

public struct Fail<Output, Failure>: Publisher where Failure: Error {
  public let error: Failure
  public init(error: Failure) { self.error = error }
  public init(outputType: Output.Type, failure: Failure) { error = failure }
  public func receive<S>(subscriber: S) where Output == S.Input, Failure == S.Failure, S: Subscriber { fail(subscriber, error) }
}
extension Fail: Equatable where Failure: Equatable {
  public static func == (lhs: Fail<Output, Failure>, rhs: Fail<Output, Failure>) -> Bool { lhs.error == rhs.error }
}

public struct Deferred<DeferredPublisher>: Publisher where DeferredPublisher: Publisher {
  public typealias Output = DeferredPublisher.Output
  public typealias Failure = DeferredPublisher.Failure
  public let createPublisher: () -> DeferredPublisher
  public init(createPublisher: @escaping () -> DeferredPublisher) { self.createPublisher = createPublisher }
  public func receive<S>(subscriber: S) where S: Subscriber, DeferredPublisher.Failure == S.Failure, DeferredPublisher.Output == S.Input {
    createPublisher().receive(subscriber: subscriber)
  }
}

/// Plays what was recorded to each subscriber.
public struct Record<Output, Failure>: Publisher where Failure: Error {
  public let recording: Recording
  public init(record: (inout Recording) -> Void) {
    var recording = Recording()
    record(&recording)
    self.init(recording: recording)
  }
  public init(recording: Recording) { self.recording = recording }
  public init(output: [Output], completion: Subscribers.Completion<Failure>) { self.init(recording: Recording(output: output, completion: completion)) }
  public func receive<S>(subscriber: S) where Output == S.Input, Failure == S.Failure, S: Subscriber {
    Series.start(subscriber, recording.output.makeIterator(), recording.completion) { [recording] in "\(recording.output)" }
  }

  public struct Recording {
    public typealias Input = Output
    public private(set) var output: [Output]
    public private(set) var completion: Subscribers.Completion<Failure>
    private var isOpen: Bool
    public init() { (output, completion, isOpen) = ([], .finished, true) }
    public init(output: [Output], completion: Subscribers.Completion<Failure> = .finished) {
      (self.output, self.completion, isOpen) = (output, completion, false)
    }
    public mutating func receive(_ input: Input) {
      precondition(isOpen, "A recording takes no output after its completion")
      output.append(input)
    }
    public mutating func receive(completion: Subscribers.Completion<Failure>) {
      precondition(isOpen, "A recording takes one completion")
      self.completion = completion
      isOpen = false
    }
  }
}
private enum RecordKeys: String, CodingKey { case recording, output, completion }
extension Record: Codable where Output: Codable, Failure: Codable {
  public init(from decoder: Decoder) throws {
    self.init(recording: try decoder.container(keyedBy: RecordKeys.self).decode(Recording.self, forKey: .recording))
  }
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: RecordKeys.self)
    try container.encode(recording, forKey: .recording)
  }
}
extension Record.Recording: Codable where Output: Codable, Failure: Codable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: RecordKeys.self)
    self.init(
      output: try container.decode([Output].self, forKey: .output),
      completion: try container.decode(Subscribers.Completion<Failure>.self, forKey: .completion))
  }
  public func encode(into encoder: Encoder) throws {
    var container = encoder.container(keyedBy: RecordKeys.self)
    try container.encode(output, forKey: .output)
    try container.encode(completion, forKey: .completion)
  }
  public func encode(to encoder: Encoder) throws { try encode(into: encoder) }
}

// MARK: - Future

/// The result of work that starts at once, for all who ask.
public final class Future<Output, Failure>: Publisher where Failure: Error {
  public typealias Promise = (Result<Output, Failure>) -> Void
  private let lock = Lock()
  private var result: Result<Output, Failure>?
  private var waiting = Listeners<Output, Failure>()

  // The promise keeps the future until it has been given a result.
  public init(_ attemptToFulfill: @escaping (@escaping Promise) -> Void) { attemptToFulfill { self.fulfill($0) } }
  deinit { lock.deallocate() }

  private func fulfill(_ result: Result<Output, Failure>) {
    lock.lock()
    guard self.result == nil else { return lock.unlock() }
    self.result = result
    let listeners = waiting.slots
    waiting = Listeners()
    lock.unlock()
    for listener in listeners { (listener as? any FutureSubscriber)?.resultArrived() }
  }
  public func receive<S>(subscriber: S) where Output == S.Input, Failure == S.Failure, S: Subscriber {
    let subscription = FutureSubscription(self, subscriber)
    subscription.start()
    lock.lock()
    let isThere = result != nil
    if !isThere { waiting.add(subscription) }
    lock.unlock()
    if isThere { subscription.resultArrived() }
  }
  fileprivate var known: Result<Output, Failure>? {
    lock.lock()
    defer { lock.unlock() }
    return result
  }
  fileprivate func remove(_ listener: Pipe<Output, Failure>) {
    lock.lock()
    waiting.remove(listener)
    lock.unlock()
  }
}
private protocol FutureSubscriber: AnyObject { func resultArrived() }
private final class FutureSubscription<Downstream: Subscriber>: Hub<Downstream>, FutureSubscriber {
  private var future: Future<Downstream.Input, Downstream.Failure>?
  private var isDone = false
  init(_ future: Future<Downstream.Input, Downstream.Failure>, _ downstream: Downstream) {
    self.future = future
    super.init(downstream, "Future")
  }
  func resultArrived() {
    lock()
    let future = future
    unlock()
    guard let result = future?.known else { return }
    lock()
    if !isDone {
      switch result {
      case .success(let value) where demand > 0:
        isDone = true
        push(value)
        push(completion: .finished)
      case .success: break
      case .failure(let error):
        isDone = true
        push(completion: .failure(error))
      }
    }
    flush()
  }
  override func asked(_ demand: Subscribers.Demand) {
    unlock()
    resultArrived()
  }
  override func ended() {
    let old = future
    future = nil
    unlock()
    old?.remove(self)
  }
}

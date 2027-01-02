// Publishers in `for await`, and what else waits.
import _Concurrency

/// Takes one value at a time: each `next()` asks for one.
@available(iOS 15.0, macOS 12.0, *)
private final class AsyncInner<Output, Failure: Error>: Subscriber, @unchecked Sendable {
  typealias Input = Output
  private let lock = Lock()
  private var upstream = Upstream()
  private var demand = Subscribers.Demand.none
  private var waiting: [UnsafeContinuation<Result<Output, Failure>?, Never>] = []
  /// Those that came although nobody waited any more.
  private var values = Queue<Output>()
  private var end: Subscribers.Completion<Failure>?
  deinit { lock.deallocate() }

  func receive(subscription: Subscription) {
    lock.lock()
    let isFirst = end == nil && upstream.start(subscription)
    let demand = demand
    self.demand = .none
    lock.unlock()
    if !isFirst { subscription.cancel() } else if demand > 0 { subscription.request(demand) }
  }
  func receive(_ input: Output) -> Subscribers.Demand {
    lock.lock()
    let next = waiting.isEmpty ? nil : waiting.removeFirst()
    if next == nil, end == nil { values.append(input) }
    lock.unlock()
    next?.resume(returning: .success(input))
    return .none
  }
  func receive(completion: Subscribers.Completion<Failure>) { finish(completion)  }
  /// The failure is said once, and then the end.
  @discardableResult private func finish(_ completion: Subscribers.Completion<Failure>) -> Subscription? {
    lock.lock()
    guard end == nil else {
      lock.unlock()
      return nil
    }
    let subscription = upstream.stop()
    var all = waiting
    waiting = []
    end = completion
    var first: Result<Output, Failure>?
    if case .failure(let error) = completion, !all.isEmpty {
      first = .failure(error)
      end = .finished
    }
    lock.unlock()
    if first != nil { all.removeFirst().resume(returning: first) }
    for continuation in all { continuation.resume(returning: nil) }
    return subscription
  }
  func cancel() {
    finish(.finished)?.cancel()
    lock.lock()
    end = .finished
    let left = values
    values.removeAll()
    lock.unlock()
    withExtendedLifetime(left) {}
  }
  func next() async -> Result<Output, Failure>? {
    await withTaskCancellationHandler {
      await withUnsafeContinuation { continuation in
        lock.lock()
        if let value = values.popFirst() {
          lock.unlock()
          return continuation.resume(returning: .success(value))
        }
        if let end {
          self.end = .finished
          lock.unlock()
          if case .failure(let error) = end { return continuation.resume(returning: .failure(error)) }
          return continuation.resume(returning: nil)
        }
        waiting.append(continuation)
        let subscription = upstream.subscription
        if subscription == nil { demand += 1 }
        lock.unlock()
        subscription?.request(.max(1))
      }
    } onCancel: {
      cancel()
    }
  }
}
/// The iterator is a value: when the last copy goes, so does the subscription.
@available(iOS 15.0, macOS 12.0, *)
private final class AsyncOwner<Output, Failure: Error> {
  let inner = AsyncInner<Output, Failure>()
  init<P: Publisher>(_ publisher: P) where P.Output == Output, P.Failure == Failure { publisher.subscribe(inner) }
  deinit { inner.cancel() }
}

@available(iOS 15.0, macOS 12.0, *)
public struct AsyncPublisher<P>: AsyncSequence where P: Publisher, P.Failure == Never {
  public typealias Element = P.Output
  public typealias AsyncIterator = Iterator
  private let publisher: P
  public init(_ publisher: P) { self.publisher = publisher }
  public struct Iterator: AsyncIteratorProtocol {
    public typealias Element = P.Output
    fileprivate let owner: AsyncOwner<P.Output, Never>
    public mutating func next() async -> P.Output? { await owner.inner.next()?.get() }
  }
  public func makeAsyncIterator() -> Iterator { Iterator(owner: AsyncOwner(publisher)) }
}
@available(iOS 15.0, macOS 12.0, *)
public struct AsyncThrowingPublisher<P>: AsyncSequence where P: Publisher {
  public typealias Element = P.Output
  public typealias AsyncIterator = Iterator
  private let publisher: P
  public init(_ publisher: P) { self.publisher = publisher }
  public struct Iterator: AsyncIteratorProtocol {
    public typealias Element = P.Output
    fileprivate let owner: AsyncOwner<P.Output, P.Failure>
    public mutating func next() async throws -> P.Output? { try await owner.inner.next()?.get() }
  }
  public func makeAsyncIterator() -> Iterator { Iterator(owner: AsyncOwner(publisher)) }
}
extension Publisher {
  @available(iOS 15.0, macOS 12.0, *)
  public var values: AsyncThrowingPublisher<Self> { AsyncThrowingPublisher(self) }
}
extension Publisher where Failure == Never {
  @available(iOS 15.0, macOS 12.0, *)
  public var values: AsyncPublisher<Self> { AsyncPublisher(self) }
}

/// Waits for the first value. Its own subscription, so that a cancelled task does not touch those of others.
@available(iOS 15.0, macOS 12.0, *)
private func value<P: Publisher>(_ future: P) async throws -> P.Output {
  let owner = AsyncOwner(future)
  guard let result = await owner.inner.next() else { throw CancellationError() }
  return try result.get()
}
extension Future {
  @available(iOS 15.0, macOS 12.0, *)
  public final var value: Output {
    get async throws { try await Combine.value(self) }
  }
}
extension Future where Failure == Never {
  @available(iOS 15.0, macOS 12.0, *)
  public final var value: Output {
    get async { await withUnsafeContinuation { continuation in self.whenKnown { continuation.resume(returning: $0) } } }
  }
}
extension Future where Failure == Never {
  /// Whether or not the task is cancelled: there is nothing to throw. The future keeps the closure.
  fileprivate func whenKnown(_ body: @escaping (Output) -> Void) { subscribe(Subscribers.Sink(receiveCompletion: { _ in }, receiveValue: body)) }
}

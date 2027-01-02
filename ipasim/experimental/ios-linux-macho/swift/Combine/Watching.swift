// Operators that change nothing and let somebody look: handleEvents, print, breakpoint, assertNoFailure.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

private class Watching<Downstream: Subscriber>: Stage<Downstream, Downstream.Input, Downstream.Failure> {
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand { active?.0.receive(input) ?? .none }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) { end()?.0.receive(completion: completion) }
}

// MARK: - Events

extension Publishers {
  public struct HandleEvents<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public var receiveSubscription: ((Subscription) -> Void)?
    public var receiveOutput: ((Output) -> Void)?
    public var receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)?
    public var receiveCancel: (() -> Void)?
    public var receiveRequest: ((Subscribers.Demand) -> Void)?
    public init(
      upstream: Upstream, receiveSubscription: ((Subscription) -> Void)? = nil, receiveOutput: ((Publishers.HandleEvents<Upstream>.Output) -> Void)? = nil,
      receiveCompletion: ((Subscribers.Completion<Publishers.HandleEvents<Upstream>.Failure>) -> Void)? = nil, receiveCancel: (() -> Void)? = nil,
      receiveRequest: ((Subscribers.Demand) -> Void)?
    ) {
      self.upstream = upstream
      self.receiveSubscription = receiveSubscription
      self.receiveOutput = receiveOutput
      self.receiveCompletion = receiveCompletion
      self.receiveCancel = receiveCancel
      self.receiveRequest = receiveRequest
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(EventHandling(subscriber, self))
    }
  }
}
private final class EventHandling<Upstream: Publisher, Downstream: Subscriber>: Watching<Downstream>
where Upstream.Output == Downstream.Input, Upstream.Failure == Downstream.Failure {
  private var events: Publishers.HandleEvents<Upstream>?
  /// What was asked for before the closure had the subscription.
  private var held: Subscribers.Demand? = Subscribers.Demand.none
  init(_ downstream: Downstream, _ events: Publishers.HandleEvents<Upstream>) {
    self.events = events
    super.init(downstream, "HandleEvents")
  }
  private var own: Publishers.HandleEvents<Upstream>? {
    lock.lock()
    defer { lock.unlock() }
    return events
  }
  /// The closures go with the end.
  private func close() -> Publishers.HandleEvents<Upstream>? {
    lock.lock()
    defer { lock.unlock() }
    defer { events = nil }
    return events
  }
  /// As in the example of the documentation: the subscriber is first, and what it asks for at once is passed on after the closure.
  override func receive(subscription: Subscription) {
    let events = own
    super.receive(subscription: subscription)
    events?.receiveSubscription?(subscription)
    lock.lock()
    let demand = held ?? .none
    held = nil
    lock.unlock()
    if demand > 0 { super.request(demand) }
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    guard let events = own, let (downstream, _) = active else { return .none }
    events.receiveOutput?(input)
    let more = downstream.receive(input)
    if more > 0 { events.receiveRequest?(more) }
    return more
  }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    guard active != nil else { return }
    close()?.receiveCompletion?(completion)
    super.receive(completion: completion)
  }
  override func request(_ demand: Subscribers.Demand) {
    own?.receiveRequest?(demand)
    lock.lock()
    let isHeld = held != nil
    held? += demand
    lock.unlock()
    if !isHeld { super.request(demand) }
  }
  override func cancel() {
    guard active != nil else { return super.cancel() }
    close()?.receiveCancel?()
    super.cancel()
  }
}

// MARK: - Print

extension Publishers {
  public struct Print<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let prefix: String
    public let upstream: Upstream
    public let stream: TextOutputStream?
    public init(upstream: Upstream, prefix: String, to stream: TextOutputStream? = nil) {
      (self.upstream, self.prefix, self.stream) = (upstream, prefix, stream)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Printing(subscriber, prefix, stream))
    }
  }
}
private final class Printing<Downstream: Subscriber>: Watching<Downstream> {
  private let prefix: String
  private var stream: TextOutputStream?
  init(_ downstream: Downstream, _ prefix: String, _ stream: TextOutputStream?) {
    (self.prefix, self.stream) = (prefix.isEmpty ? "" : prefix + ": ", stream)
    super.init(downstream, "Print")
  }
  // The stream is written to with the lock held: its lines are not to be torn. Nothing in it can come back here.
  private func say(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    if stream == nil { Swift.print(prefix + text) } else { stream!.write(prefix + text + "\n") }
  }
  private func say(_ demand: Subscribers.Demand, _ what: String) { say(demand.max.map { "\(what) max: (\($0))" } ?? "\(what) unlimited") }

  override func receive(subscription: Subscription) {
    say("receive subscription: (\(subscription))")
    super.receive(subscription: subscription)
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    say("receive value: (\(input))")
    let more = super.receive(input)
    if more > 0 { say(more, "request") }
    return more
  }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    switch completion {
    case .finished: say("receive finished")
    case .failure(let error): say("receive error: (\(error))")
    }
    super.receive(completion: completion)
  }
  override func request(_ demand: Subscribers.Demand) {
    say(demand, "request")
    super.request(demand)
  }
  override func cancel() {
    if active != nil { say("receive cancel") }
    super.cancel()
  }
}

// MARK: - Stopping

extension Publishers {
  public struct Breakpoint<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let receiveSubscription: ((Subscription) -> Bool)?
    public let receiveOutput: ((Upstream.Output) -> Bool)?
    public let receiveCompletion: ((Subscribers.Completion<Failure>) -> Bool)?
    public init(
      upstream: Upstream, receiveSubscription: ((Subscription) -> Bool)? = nil, receiveOutput: ((Upstream.Output) -> Bool)? = nil,
      receiveCompletion: ((Subscribers.Completion<Publishers.Breakpoint<Upstream>.Failure>) -> Bool)? = nil
    ) {
      self.upstream = upstream
      self.receiveSubscription = receiveSubscription
      self.receiveOutput = receiveOutput
      self.receiveCompletion = receiveCompletion
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Breaking(subscriber, self))
    }
  }
}
private final class Breaking<Upstream: Publisher, Downstream: Subscriber>: Watching<Downstream>
where Upstream.Output == Downstream.Input, Upstream.Failure == Downstream.Failure {
  private let events: Publishers.Breakpoint<Upstream>
  init(_ downstream: Downstream, _ events: Publishers.Breakpoint<Upstream>) {
    self.events = events
    super.init(downstream, "Breakpoint")
  }
  private func stop(if isWanted: Bool?) { if isWanted == true { raise(SIGTRAP) } }
  override func receive(subscription: Subscription) {
    stop(if: events.receiveSubscription?(subscription))
    super.receive(subscription: subscription)
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    stop(if: events.receiveOutput?(input))
    return super.receive(input)
  }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    stop(if: events.receiveCompletion?(completion))
    super.receive(completion: completion)
  }
}

extension Publishers {
  public struct AssertNoFailure<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Never
    public let upstream: Upstream
    public let prefix: String
    public let file: StaticString
    public let line: UInt
    public init(upstream: Upstream, prefix: String, file: StaticString, line: UInt) {
      (self.upstream, self.prefix, self.file, self.line) = (upstream, prefix, file, line)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Never {
      upstream.subscribe(
        Filtering<S, Output, Upstream.Failure>(
          subscriber, "AssertNoFailure",
          convert: { [prefix, file, line] in fatalError((prefix.isEmpty ? "" : prefix + ": ") + "\($0)", file: file, line: line) }
        ) { .emit($0) })
    }
  }
}

extension Publisher {
  public func handleEvents(
    receiveSubscription: ((Subscription) -> Void)? = nil, receiveOutput: ((Output) -> Void)? = nil,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil, receiveCancel: (() -> Void)? = nil,
    receiveRequest: ((Subscribers.Demand) -> Void)? = nil
  ) -> Publishers.HandleEvents<Self> {
    .init(
      upstream: self, receiveSubscription: receiveSubscription, receiveOutput: receiveOutput, receiveCompletion: receiveCompletion,
      receiveCancel: receiveCancel, receiveRequest: receiveRequest)
  }
  public func print(_ prefix: String = "", to stream: TextOutputStream? = nil) -> Publishers.Print<Self> {
    .init(upstream: self, prefix: prefix, to: stream)
  }
  public func breakpoint(
    receiveSubscription: ((Subscription) -> Bool)? = nil, receiveOutput: ((Output) -> Bool)? = nil,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Bool)? = nil
  ) -> Publishers.Breakpoint<Self> {
    .init(upstream: self, receiveSubscription: receiveSubscription, receiveOutput: receiveOutput, receiveCompletion: receiveCompletion)
  }
  public func breakpointOnError() -> Publishers.Breakpoint<Self> {
    breakpoint(receiveCompletion: { if case .failure = $0 { true } else { false } })
  }
  public func assertNoFailure(_ prefix: String = "", file: StaticString = #file, line: UInt = #line) -> Publishers.AssertNoFailure<Self> {
    .init(upstream: self, prefix: prefix, file: file, line: line)
  }
}

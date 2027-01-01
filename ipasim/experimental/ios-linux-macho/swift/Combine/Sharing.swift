// Several subscribers of one subscription: multicast, share, autoconnect, makeConnectable.

extension Publishers {
  public final class Multicast<Upstream, SubjectType>: ConnectablePublisher
  where Upstream: Publisher, SubjectType: Subject, Upstream.Failure == SubjectType.Failure, Upstream.Output == SubjectType.Output {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public final let upstream: Upstream
    public final let createSubject: () -> SubjectType
    private let lock = Lock()
    private var made: SubjectType?

    public init(upstream: Upstream, createSubject: @escaping () -> SubjectType) { (self.upstream, self.createSubject) = (upstream, createSubject) }
    deinit { lock.deallocate() }

    /// One for all subscribers, made for the first of them or for the connection.
    private var subject: SubjectType {
      lock.lock()
      if let made {
        lock.unlock()
        return made
      }
      lock.unlock()
      let new = createSubject()
      lock.lock()
      defer { lock.unlock() }
      if let made { return made }
      made = new
      return new
    }
    public final func receive<S>(subscriber: S) where S: Subscriber, SubjectType.Failure == S.Failure, SubjectType.Output == S.Input {
      subject.subscribe(subscriber)
    }
    public final func connect() -> Cancellable { upstream.subscribe(subject) }
  }

  public struct MakeConnectable<Upstream>: ConnectablePublisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    private let inner: Multicast<Upstream, PassthroughSubject<Output, Failure>>
    public init(upstream: Upstream) { inner = Multicast(upstream: upstream) { PassthroughSubject() } }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      inner.receive(subscriber: subscriber)
    }
    public func connect() -> Cancellable { inner.connect() }
  }

  /// Connects when the first subscriber comes and lets go when the last one has left.
  public class Autoconnect<Upstream>: Publisher where Upstream: ConnectablePublisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public final let upstream: Upstream
    private let lock = Lock()
    private var count = 0
    private var connection: Cancellable?

    public init(upstream: Upstream) { self.upstream = upstream }
    deinit { lock.deallocate() }

    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      lock.lock()
      count += 1
      let isFirst = count == 1
      lock.unlock()
      upstream.subscribe(Counted(subscriber, "Autoconnect") { self.left() })
      guard isFirst else { return }
      let new = upstream.connect()
      lock.lock()
      // It may all be over already.
      let isWanted = count > 0
      if isWanted { connection = new }
      lock.unlock()
      if !isWanted { new.cancel() }
    }
    private func left() {
      lock.lock()
      count -= 1
      let old = count == 0 ? connection : nil
      if count == 0 { connection = nil }
      lock.unlock()
      old?.cancel()
    }
  }

  public final class Share<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public final let upstream: Upstream
    private let inner: Autoconnect<Multicast<Upstream, PassthroughSubject<Output, Failure>>>
    public init(upstream: Upstream) {
      self.upstream = upstream
      inner = Autoconnect(upstream: Multicast(upstream: upstream) { PassthroughSubject() })
    }
    public final func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      inner.receive(subscriber: subscriber)
    }
  }
}
extension Publishers.Share: Equatable {
  public static func == (lhs: Publishers.Share<Upstream>, rhs: Publishers.Share<Upstream>) -> Bool { lhs === rhs }
}

private final class Counted<Downstream: Subscriber>: Stage<Downstream, Downstream.Input, Downstream.Failure> {
  private let left: () -> Void
  init(_ downstream: Downstream, _ name: String, _ left: @escaping () -> Void) {
    self.left = left
    super.init(downstream, name)
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand { active?.0.receive(input) ?? .none }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    guard let (downstream, _) = end() else { return }
    left()
    downstream.receive(completion: completion)
  }
  override func cancel() {
    guard let (_, subscription) = end() else { return }
    subscription.cancel()
    left()
  }
}

extension ConnectablePublisher {
  public func autoconnect() -> Publishers.Autoconnect<Self> { .init(upstream: self) }
}
extension Publisher {
  public func multicast<S>(_ createSubject: @escaping () -> S) -> Publishers.Multicast<Self, S>
  where S: Subject, Failure == S.Failure, Output == S.Output {
    .init(upstream: self, createSubject: createSubject)
  }
  public func multicast<S>(subject: S) -> Publishers.Multicast<Self, S> where S: Subject, Failure == S.Failure, Output == S.Output {
    .init(upstream: self) { subject }
  }
  public func share() -> Publishers.Share<Self> { .init(upstream: self) }
}
extension Publisher where Failure == Never {
  public func makeConnectable() -> Publishers.MakeConnectable<Self> { .init(upstream: self) }
}

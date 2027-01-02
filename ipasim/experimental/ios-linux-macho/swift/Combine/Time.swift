// Operators that use a scheduler, and the buffer.

// MARK: - Handing over

extension Publishers {
  public struct ReceiveOn<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let scheduler: Context
    public let options: Context.SchedulerOptions?
    public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
      (self.upstream, self.scheduler, self.options) = (upstream, scheduler, options)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Handing(subscriber, "ReceiveOn") { [scheduler, options] in scheduler.schedule(options: options, $0) })
    }
  }
  public struct Delay<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let interval: Context.SchedulerTimeType.Stride
    public let tolerance: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let options: Context.SchedulerOptions?
    public init(
      upstream: Upstream, interval: Context.SchedulerTimeType.Stride, tolerance: Context.SchedulerTimeType.Stride, scheduler: Context,
      options: Context.SchedulerOptions? = nil
    ) {
      (self.upstream, self.interval, self.tolerance, self.scheduler, self.options) = (upstream, interval, tolerance, scheduler, options)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(
        Handing(subscriber, "Delay") { [interval, tolerance, scheduler, options] in
          scheduler.schedule(after: scheduler.now.advanced(by: interval), tolerance: tolerance, options: options, $0)
        })
    }
  }
  public struct SubscribeOn<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let scheduler: Context
    public let options: Context.SchedulerOptions?
    public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
      (self.upstream, self.scheduler, self.options) = (upstream, scheduler, options)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      let stage = Asking(subscriber) { [scheduler, options] in scheduler.schedule(options: options, $0) }
      scheduler.schedule(options: options) { [upstream] in upstream.subscribe(stage) }
    }
  }
}
/// What happens above happens below in a block of the scheduler: one for each event. Each block says the oldest one that is left, so that
/// the order is kept on a scheduler that runs several at once, or two of the same time in another order.
private final class Handing<Downstream: Subscriber>: Relay<Downstream, Downstream.Input, Downstream.Failure> {
  private let schedule: (@escaping () -> Void) -> Void
  private var values = Queue<Downstream.Input>()
  private var end: Subscribers.Completion<Downstream.Failure>?

  init(_ downstream: Downstream, _ name: String, _ schedule: @escaping (@escaping () -> Void) -> Void) {
    self.schedule = schedule
    super.init(downstream, name)
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    lock()
    guard isOpen else {
      unlock()
      return .none
    }
    values.append(input)
    unlock()
    schedule(next)
    return .none
  }
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    end = completion
    unlock()
    schedule(next)
  }
  override func started() { deliver(schedule) }
  private func next() {
    lock()
    if let value = values.popFirst() { push(value) } else if let end { push(completion: end) }
    flush()
  }
  override func ended() {
    let left = values
    values.removeAll()
    super.ended()
    withExtendedLifetime(left) {}
  }
}
private final class Asking<Downstream: Subscriber>: Stage<Downstream, Downstream.Input, Downstream.Failure> {
  private let schedule: (@escaping () -> Void) -> Void
  init(_ downstream: Downstream, _ schedule: @escaping (@escaping () -> Void) -> Void) {
    self.schedule = schedule
    super.init(downstream, "SubscribeOn")
  }
  override func request(_ demand: Subscribers.Demand) { schedule { super.request(demand) } }
  override func cancel() { if let (_, subscription) = end() { schedule { subscription.cancel() } } }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand { active?.0.receive(input) ?? .none }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) { end()?.0.receive(completion: completion) }
}

extension Publisher {
  public func receive<S>(on scheduler: S, options: S.SchedulerOptions? = nil) -> Publishers.ReceiveOn<Self, S> where S: Scheduler {
    .init(upstream: self, scheduler: scheduler, options: options)
  }
  public func subscribe<S>(on scheduler: S, options: S.SchedulerOptions? = nil) -> Publishers.SubscribeOn<Self, S> where S: Scheduler {
    .init(upstream: self, scheduler: scheduler, options: options)
  }
  public func delay<S>(
    for interval: S.SchedulerTimeType.Stride, tolerance: S.SchedulerTimeType.Stride? = nil, scheduler: S, options: S.SchedulerOptions? = nil
  ) -> Publishers.Delay<Self, S> where S: Scheduler {
    .init(upstream: self, interval: interval, tolerance: tolerance ?? scheduler.minimumTolerance, scheduler: scheduler, options: options)
  }
}

// MARK: - Fewer values

extension Publishers {
  public struct Debounce<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let dueTime: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let options: Context.SchedulerOptions?
    public init(upstream: Upstream, dueTime: Context.SchedulerTimeType.Stride, scheduler: Context, options: Context.SchedulerOptions?) {
      (self.upstream, self.dueTime, self.scheduler, self.options) = (upstream, dueTime, scheduler, options)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Debouncing(subscriber, dueTime, scheduler, options))
    }
  }
  public struct Throttle<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let interval: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let latest: Bool
    public init(upstream: Upstream, interval: Context.SchedulerTimeType.Stride, scheduler: Context, latest: Bool) {
      (self.upstream, self.interval, self.scheduler, self.latest) = (upstream, interval, scheduler, latest)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Throttling(subscriber, interval, scheduler, latest))
    }
  }
}
/// Takes all that there is, and says what it wants when it wants: a value that nobody has asked for by then is lost.
private class Sampling<Downstream: Subscriber>: Relay<Downstream, Downstream.Input, Downstream.Failure> {
  final override func subscribed(to subscription: Subscription) { requestAll = subscription }
  private var requestAll: Subscription?
  final override func asked(_ demand: Subscribers.Demand) {
    let subscription = requestAll
    requestAll = nil
    unlock()
    subscription?.request(.unlimited)
  }
  override func ended() {
    requestAll = nil
    super.ended()
  }
}
private final class Debouncing<Downstream: Subscriber, Context: Scheduler>: Sampling<Downstream> {
  private let dueTime: Context.SchedulerTimeType.Stride, scheduler: Context, options: Context.SchedulerOptions?
  private var latest: Downstream.Input?, count = 0

  init(_ downstream: Downstream, _ dueTime: Context.SchedulerTimeType.Stride, _ scheduler: Context, _ options: Context.SchedulerOptions?) {
    (self.dueTime, self.scheduler, self.options) = (dueTime, scheduler, options)
    super.init(downstream, "Debounce")
  }
  override func started() { deliver { scheduler.schedule(options: options, $0) } }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    lock()
    guard isOpen else {
      unlock()
      return .none
    }
    let old = latest
    latest = input
    count += 1
    let own = count
    unlock()
    withExtendedLifetime(old) {}
    scheduler.schedule(after: scheduler.now.advanced(by: dueTime), tolerance: scheduler.minimumTolerance, options: options) {
      self.lock()
      if own == self.count, let value = self.latest, self.demand > 0 {
        self.latest = nil
        self.push(value)
      }
      self.flush()
    }
    return .none
  }
  /// The value that is waiting is dropped with it.
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    count += 1
    unlock()
    scheduler.schedule(options: options) {
      self.lock()
      self.push(completion: completion)
      self.flush()
    }
  }
}
/// The first value goes at once, and after each there is quiet for the interval.
private final class Throttling<Downstream: Subscriber, Context: Scheduler>: Sampling<Downstream> {
  private let interval: Context.SchedulerTimeType.Stride, scheduler: Context, latest: Bool
  private var quietUntil: Context.SchedulerTimeType?
  /// It is to be said when the interval ends. There is a block for it then.
  private var pending: Downstream.Input?
  private var end: Subscribers.Completion<Downstream.Failure>?

  init(_ downstream: Downstream, _ interval: Context.SchedulerTimeType.Stride, _ scheduler: Context, _ latest: Bool) {
    (self.interval, self.scheduler, self.latest) = (interval, scheduler, latest)
    super.init(downstream, "Throttle")
  }
  override func started() { deliver { scheduler.schedule(options: nil, $0) } }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    let now = scheduler.now
    var old: Downstream.Input?
    lock()
    guard isOpen else {
      unlock()
      return .none
    }
    if pending != nil {
      if latest { (old, pending) = (pending, input) }
      unlock()
      withExtendedLifetime(old) {}
      return .none
    }
    pending = input
    let time = quietUntil
    unlock()
    if let time, time > now {
      scheduler.schedule(after: time, tolerance: scheduler.minimumTolerance, options: nil, fire)
    } else {
      scheduler.schedule(options: nil, fire)
    }
    return .none
  }
  private func fire() {
    let now = scheduler.now
    lock()
    if let value = pending {
      pending = nil
      quietUntil = now.advanced(by: interval)
      if demand > 0 { push(value) }
    }
    if let end { push(completion: end) }
    flush()
  }
  // UNDOCUMENTED: a value that is waiting is still said at its time, and the end after it. A failure does not wait.
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    end = completion
    if case .failure = completion { pending = nil }
    let isWaiting = pending != nil
    unlock()
    if !isWaiting { scheduler.schedule(options: nil, fire) }
  }
}
extension Publisher {
  public func debounce<S>(for dueTime: S.SchedulerTimeType.Stride, scheduler: S, options: S.SchedulerOptions? = nil) -> Publishers.Debounce<Self, S>
  where S: Scheduler {
    .init(upstream: self, dueTime: dueTime, scheduler: scheduler, options: options)
  }
  public func throttle<S>(for interval: S.SchedulerTimeType.Stride, scheduler: S, latest: Bool) -> Publishers.Throttle<Self, S> where S: Scheduler {
    .init(upstream: self, interval: interval, scheduler: scheduler, latest: latest)
  }
}

// MARK: - Watching the clock

extension Publishers {
  public struct Timeout<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let interval: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let options: Context.SchedulerOptions?
    public let customError: (() -> Failure)?
    public init(
      upstream: Upstream, interval: Context.SchedulerTimeType.Stride, scheduler: Context, options: Context.SchedulerOptions?,
      customError: (() -> Publishers.Timeout<Upstream, Context>.Failure)?
    ) {
      (self.upstream, self.interval, self.scheduler, self.options, self.customError) = (upstream, interval, scheduler, options, customError)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Timing(subscriber, interval, scheduler, options, customError))
    }
  }
  public struct MeasureInterval<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = Context.SchedulerTimeType.Stride
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let scheduler: Context
    public init(upstream: Upstream, scheduler: Context) { (self.upstream, self.scheduler) = (upstream, scheduler) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Context.SchedulerTimeType.Stride {
      upstream.subscribe(Measuring<S, Upstream.Output, Context>(subscriber, scheduler))
    }
  }
}
/// Delivers on the scheduler, like ReceiveOn. One block at a time watches: when it runs and there was a value meanwhile, it waits for the rest.
private final class Timing<Downstream: Subscriber, Context: Scheduler>: Relay<Downstream, Downstream.Input, Downstream.Failure> {
  private let interval: Context.SchedulerTimeType.Stride, scheduler: Context, options: Context.SchedulerOptions?
  private let customError: (() -> Downstream.Failure)?
  private var values = Queue<Downstream.Input>(), end: Subscribers.Completion<Downstream.Failure>?
  private var deadline: Context.SchedulerTimeType

  init(
    _ downstream: Downstream, _ interval: Context.SchedulerTimeType.Stride, _ scheduler: Context, _ options: Context.SchedulerOptions?,
    _ customError: (() -> Downstream.Failure)?
  ) {
    (self.interval, self.scheduler, self.options, self.customError) = (interval, scheduler, options, customError)
    deadline = scheduler.now.advanced(by: interval)
    super.init(downstream, "Timeout")
  }
  override func subscribed(to subscription: Subscription) {
    let time = scheduler.now.advanced(by: interval)
    lock()
    deadline = time
    unlock()
    watch(time)
  }
  private func watch(_ time: Context.SchedulerTimeType) {
    scheduler.schedule(after: time, tolerance: scheduler.minimumTolerance, options: options) { [weak self] in self?.check(time) }
  }
  private func check(_ time: Context.SchedulerTimeType) {
    lock()
    guard isOpen, end == nil else { return unlock() }
    guard deadline <= time else {
      let next = deadline
      unlock()
      return watch(next)
    }
    unlock()
    let completion = customError.map { Subscribers.Completion.failure($0()) } ?? .finished
    lock()
    push(completion: completion)
    flush()
  }
  override func started() { deliver { scheduler.schedule(options: options, $0) } }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    let time = scheduler.now.advanced(by: interval)
    lock()
    guard isOpen else {
      unlock()
      return .none
    }
    deadline = time
    values.append(input)
    unlock()
    scheduler.schedule(options: options, next)
    return .none
  }
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    end = completion
    unlock()
    scheduler.schedule(options: options, next)
  }
  private func next() {
    lock()
    if let value = values.popFirst() { push(value) } else if let end { push(completion: end) }
    flush()
  }
}
private final class Measuring<Downstream: Subscriber, Input, Context: Scheduler>: Stage<Downstream, Input, Downstream.Failure>
where Downstream.Input == Context.SchedulerTimeType.Stride {
  private let scheduler: Context
  private var last: Context.SchedulerTimeType
  init(_ downstream: Downstream, _ scheduler: Context) {
    self.scheduler = scheduler
    last = scheduler.now
    super.init(downstream, "MeasureInterval")
  }
  override func receive(subscription: Subscription) {
    last = scheduler.now
    super.receive(subscription: subscription)
  }
  override func receive(_ input: Input) -> Subscribers.Demand {
    let now = scheduler.now
    let interval = last.distance(to: now)
    last = now
    return active?.0.receive(interval) ?? .none
  }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) { end()?.0.receive(completion: completion) }
}
extension Publisher {
  public func timeout<S>(
    _ interval: S.SchedulerTimeType.Stride, scheduler: S, options: S.SchedulerOptions? = nil, customError: (() -> Failure)? = nil
  ) -> Publishers.Timeout<Self, S> where S: Scheduler {
    .init(upstream: self, interval: interval, scheduler: scheduler, options: options, customError: customError)
  }
  public func measureInterval<S>(using scheduler: S, options: S.SchedulerOptions? = nil) -> Publishers.MeasureInterval<Self, S> where S: Scheduler {
    .init(upstream: self, scheduler: scheduler)
  }
}

// MARK: - Groups

extension Publishers {
  public enum TimeGroupingStrategy<Context> where Context: Scheduler {
    case byTime(Context, Context.SchedulerTimeType.Stride)
    case byTimeOrCount(Context, Context.SchedulerTimeType.Stride, Int)
  }
  public struct CollectByTime<Upstream, Context>: Publisher where Upstream: Publisher, Context: Scheduler {
    public typealias Output = [Upstream.Output]
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let strategy: Publishers.TimeGroupingStrategy<Context>
    public let options: Context.SchedulerOptions?
    public init(upstream: Upstream, strategy: Publishers.TimeGroupingStrategy<Context>, options: Context.SchedulerOptions?) {
      (self.upstream, self.strategy, self.options) = (upstream, strategy, options)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == [Upstream.Output] {
      switch strategy {
      case .byTime(let scheduler, let interval):
        upstream.subscribe(TimeGrouping<S, Upstream.Output, Context>(subscriber, scheduler, interval, nil, options))
      case .byTimeOrCount(let scheduler, let interval, let count):
        upstream.subscribe(TimeGrouping<S, Upstream.Output, Context>(subscriber, scheduler, interval, count, options))
      }
    }
  }
}
/// UNDOCUMENTED: an interval without a value says nothing, and a group that nobody wants yet goes on growing.
private final class TimeGrouping<Downstream: Subscriber, Element, Context: Scheduler>: Relay<Downstream, Element, Downstream.Failure>
where Downstream.Input == [Element] {
  private let scheduler: Context, interval: Context.SchedulerTimeType.Stride, count: Int?, options: Context.SchedulerOptions?
  private var group: [Element] = [], timer: Cancellable?, hasAsked = false

  init(
    _ downstream: Downstream, _ scheduler: Context, _ interval: Context.SchedulerTimeType.Stride, _ count: Int?, _ options: Context.SchedulerOptions?
  ) {
    (self.scheduler, self.interval, self.count, self.options) = (scheduler, interval, count, options)
    super.init(downstream, "CollectByTime")
  }
  override func subscribed(to subscription: Subscription) {
    let timer = scheduler.schedule(
      after: scheduler.now.advanced(by: interval), interval: interval, tolerance: scheduler.minimumTolerance, options: options
    ) { [weak self] in
      guard let self else { return }
      self.lock()
      self.say()
      self.flush()
    }
    lock()
    guard isOpen, !upstream.isDone else {
      unlock()
      return timer.cancel()
    }
    self.timer = timer
    unlock()
  }
  /// With the lock held.
  private func say() {
    guard !group.isEmpty, demand > 0 else { return }
    push(group)
    group = []
  }
  override func receive(_ input: Element) -> Subscribers.Demand {
    lock()
    group.append(input)
    if let count, group.count >= count { say() }
    flush()
    return .none
  }
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    if case .finished = completion { say() }
    push(completion: completion)
    flush()
  }
  override func asked(_ demand: Subscribers.Demand) {
    // By time alone nobody knows how many it takes.
    if let count { return super.asked(demand * count) }
    if hasAsked { return unlock() }
    hasAsked = true
    super.asked(.unlimited)
  }
  override func ended() {
    let old = timer
    timer = nil
    super.ended()
    old?.cancel()
  }
}
extension Publisher {
  public func collect<S>(_ strategy: Publishers.TimeGroupingStrategy<S>, options: S.SchedulerOptions? = nil) -> Publishers.CollectByTime<Self, S>
  where S: Scheduler {
    .init(upstream: self, strategy: strategy, options: options)
  }
}

// MARK: - Buffer

extension Publishers {
  public enum PrefetchStrategy: Hashable {
    case keepFull
    case byRequest
    public static func == (a: PrefetchStrategy, b: PrefetchStrategy) -> Bool {
      switch (a, b) {
      case (.keepFull, .keepFull), (.byRequest, .byRequest): true
      default: false
      }
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(self == .keepFull ? 0 : 1) }
  }
  public enum BufferingStrategy<Failure> where Failure: Error {
    case dropNewest
    case dropOldest
    case customError(() -> Failure)
  }
  public struct Buffer<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let size: Int
    public let prefetch: Publishers.PrefetchStrategy
    public let whenFull: Publishers.BufferingStrategy<Failure>
    public init(
      upstream: Upstream, size: Int, prefetch: Publishers.PrefetchStrategy, whenFull: Publishers.BufferingStrategy<Publishers.Buffer<Upstream>.Failure>
    ) {
      (self.upstream, self.size, self.prefetch, self.whenFull) = (upstream, size, prefetch, whenFull)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Buffering(subscriber, size, prefetch, whenFull))
    }
  }
}
private final class Buffering<Downstream: Subscriber>: Relay<Downstream, Downstream.Input, Downstream.Failure> {
  private let size: Int, isKeptFull: Bool, whenFull: Publishers.BufferingStrategy<Downstream.Failure>
  private var values = Queue<Downstream.Input>(), end: Subscribers.Completion<Downstream.Failure>?

  init(
    _ downstream: Downstream, _ size: Int, _ prefetch: Publishers.PrefetchStrategy, _ whenFull: Publishers.BufferingStrategy<Downstream.Failure>
  ) {
    precondition(size >= 0, "A buffer has a size")
    (self.size, isKeptFull, self.whenFull) = (size, prefetch == .keepFull, whenFull)
    super.init(downstream, "Buffer")
  }
  override func subscribed(to subscription: Subscription) { if isKeptFull, size > 0 { subscription.request(.max(size)) } }

  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    var old: Downstream.Input?
    lock()
    guard isOpen else {
      unlock()
      return .none
    }
    if values.isEmpty, demand > 0 {
      push(input)
      flush()
      return isKeptFull ? .max(1) : .none
    }
    if values.count < size {
      values.append(input)
    } else {
      switch whenFull {
      case .dropNewest: break
      case .dropOldest: if size > 0 { old = values.popFirst(); values.append(input) }
      case .customError(let make):
        unlock()
        let error = make()
        lock()
        let subscription = upstream.stop()
        end = .failure(error)
        say()
        flush()
        subscription?.cancel()
        return .none
      }
    }
    unlock()
    withExtendedLifetime(old) {}
    return .none
  }
  /// With the lock held: as many as are wanted, and the end after the last. Returns their number.
  @discardableResult private func say() -> Int {
    var count = 0
    while demand > 0, let value = values.popFirst() {
      push(value)
      count += 1
    }
    if values.isEmpty, let end { push(completion: end) }
    return count
  }
  override func finished(_ completion: Subscribers.Completion<Downstream.Failure>) {
    end = completion
    say()
    flush()
  }
  override func asked(_ demand: Subscribers.Demand) {
    let count = say()
    let subscription = upstream.subscription
    flush()
    if !isKeptFull { subscription?.request(demand) } else if count > 0 { subscription?.request(.max(count)) }
  }
}
extension Publisher {
  public func buffer(size: Int, prefetch: Publishers.PrefetchStrategy, whenFull: Publishers.BufferingStrategy<Failure>) -> Publishers.Buffer<Self> {
    .init(upstream: self, size: size, prefetch: prefetch, whenFull: whenFull)
  }
}

import Combine

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class Work { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run } }
/// Runs it on `count` threads at once and waits for them.
func inParallel(_ count: Int, _ body: @escaping (Int) -> Void) {
  var threads: [pthread_t] = []
  for index in 0..<count {
    #if canImport(Darwin)
    var thread: pthread_t?
    pthread_create(&thread, nil, { Unmanaged<Work>.fromOpaque($0!).takeRetainedValue().run(); return nil }, Unmanaged.passRetained(Work { body(index) }).toOpaque())
    threads.append(thread!)
    #else
    var thread = pthread_t()
    pthread_create(&thread, nil, { Unmanaged<Work>.fromOpaque($0!).takeRetainedValue().run(); return nil }, Unmanaged.passRetained(Work { body(index) }).toOpaque())
    threads.append(thread)
    #endif
  }
  for thread in threads { pthread_join(thread, nil) }
}

/// A subscriber that would notice two calls at once.
private final class Guarded<Input, Failure: Error>: Subscriber {
  var count = 0, inside = 0, overlaps = 0, ends = 0
  private var lock = pthread_mutex_t()
  let limit: Subscribers.Demand
  var last: ((Input) -> Void)?
  init(_ limit: Subscribers.Demand = .unlimited) { self.limit = limit; pthread_mutex_init(&lock, nil) }
  func receive(subscription: Subscription) { subscription.request(limit) }
  private func enter(_ step: Int) {
    pthread_mutex_lock(&lock)
    inside += step
    if inside > 1 { overlaps += 1 }
    pthread_mutex_unlock(&lock)
  }
  func receive(_ input: Input) -> Subscribers.Demand {
    enter(1)
    count += 1
    last?(input)
    enter(-1)
    return .none
  }
  func receive(completion: Subscribers.Completion<Failure>) { enter(1); ends += 1; enter(-1) }
}

/// One thread that does what is scheduled, without regard to the time.
private final class Worker: Scheduler, @unchecked Sendable {
  typealias SchedulerTimeType = Clock.SchedulerTimeType
  typealias SchedulerOptions = Never
  private var lock = pthread_mutex_t(), signal = pthread_cond_t(), tasks: [() -> Void] = [], isDone = false, isGone = false
  let now = SchedulerTimeType(time: 0), minimumTolerance: SchedulerTimeType.Stride = 0
  init() {
    pthread_mutex_init(&lock, nil)
    pthread_cond_init(&signal, nil)
    Task.detached { inParallel(1) { _ in self.run() } }
  }
  private func run() {
    pthread_mutex_lock(&lock)
    while !tasks.isEmpty || !isDone {
      if tasks.isEmpty { pthread_cond_wait(&signal, &lock); continue }
      let task = tasks.removeFirst()
      pthread_mutex_unlock(&lock)
      task()
      pthread_mutex_lock(&lock)
    }
    isGone = true
    pthread_cond_broadcast(&signal)
    pthread_mutex_unlock(&lock)
  }
  func finish() {
    pthread_mutex_lock(&lock)
    isDone = true
    pthread_cond_broadcast(&signal)
    while !isGone { pthread_cond_wait(&signal, &lock) }
    pthread_mutex_unlock(&lock)
  }
  func schedule(options: Never?, _ action: @escaping () -> Void) {
    pthread_mutex_lock(&lock)
    tasks.append(action)
    pthread_cond_broadcast(&signal)
    pthread_mutex_unlock(&lock)
  }
  func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: Never?, _ action: @escaping () -> Void) {
    if date == now { schedule(options: nil, action) }
  }
  func schedule(
    after date: SchedulerTimeType, interval: SchedulerTimeType.Stride, tolerance: SchedulerTimeType.Stride, options: Never?, _ action: @escaping () -> Void
  ) -> Cancellable { AnyCancellable {} }
}

func threads() {
  let rounds = 2000
  let subjects = (0..<4).map { _ in PassthroughSubject<Int, Never>() }
  let merged = Guarded<Int, Never>(), latest = Guarded<(Int, Int), Never>(), zipped = Guarded<(Int, Int), Never>(), single = Guarded<Int, Never>()
  Publishers.MergeMany(subjects).subscribe(merged)
  subjects[0].combineLatest(subjects[1]).subscribe(latest)
  subjects[2].zip(subjects[3]).subscribe(zipped)
  let current = CurrentValueSubject<Int, Never>(0)
  current.subscribe(single)
  inParallel(4) { n in
    for i in 0..<rounds {
      subjects[n].send(i)
      current.send(i)
    }
    subjects[n].send(completion: .finished)
  }
  expect(merged.count, 4 * rounds)
  expect(merged.overlaps + latest.overlaps + zipped.overlaps + single.overlaps, 0)
  expect(merged.ends + latest.ends + zipped.ends, 3)
  expect(zipped.count, rounds)
  expect(single.count, 4 * rounds + 1)
  let limited = Guarded<Int, Never>(.max(100))
  let busy = PassthroughSubject<Int, Never>()
  busy.flatMap { Just($0) }.subscribe(limited)
  inParallel(4) { _ in for i in 0..<rounds { busy.send(i) } }
  expect(limited.count, 100, "no more than it asked for")

  // A value that is sent while a subscriber comes is not told twice, as the kept one and as the new one.
  let counter = CurrentValueSubject<Int, Never>(0), twice = Box(0)
  inParallel(2) { n in
    if n == 0 { for i in 1...30 * rounds { counter.send(i) } }
    while n == 1, counter.value < 30 * rounds {
      var last = -1
      counter.sink { if $0 == last { twice.value += 1 }; last = $0 }.cancel()
    }
  }
  expect(twice.value, 0, "values told twice")

  // What a scheduler delivers comes on its thread, also when the subscription is still being handed over on another.
  for _ in 0..<50 {
    let own = pthread_self(), strays = Box(0), worker = Worker()
    let sinks = [
      AnyCancellable((1...20).publisher.receive(on: worker).sink { _ in if pthread_equal(own, pthread_self()) != 0 { strays.value += 1 } }),
      AnyCancellable((1...20).publisher.delay(for: 0, scheduler: worker).sink { _ in if pthread_equal(own, pthread_self()) != 0 { strays.value += 1 } }),
      AnyCancellable((1...20).publisher.throttle(for: 0, scheduler: worker, latest: true).sink { _ in if pthread_equal(own, pthread_self()) != 0 { strays.value += 1 } }),
      AnyCancellable((1...20).publisher.debounce(for: 0, scheduler: worker).sink { _ in if pthread_equal(own, pthread_self()) != 0 { strays.value += 1 } }),
      AnyCancellable((1...20).publisher.timeout(.seconds(9), scheduler: worker).sink { _ in if pthread_equal(own, pthread_self()) != 0 { strays.value += 1 } }),
    ]
    worker.finish()
    withExtendedLifetime(sinks) {}
    if strays.value != 0 { expect(strays.value, 0, "on the thread of the scheduler") }
  }

  // Coming and going while values are sent; a cancelled one is not kept.
  final class Token {}
  weak var token: Token?
  do {
    let held = Token()
    token = held
    inParallel(4) { n in
      for i in 0..<rounds {
        if n == 0 { busy.send(i) } else { busy.sink { _ in _ = held }.cancel() }
      }
    }
  }
  expect(token == nil, true)

  final class Model: ObservableObject { @Published var a = 0; @Published var b = 0 }
  for _ in 0..<50 {
    let model = Model()
    let all = Box<[ObjectIdentifier]>([]), lock = Box(pthread_mutex_t())
    pthread_mutex_init(&lock.value, nil)
    inParallel(4) { _ in
      let own = model.objectWillChange
      pthread_mutex_lock(&lock.value)
      all.value.append(ObjectIdentifier(own))
      pthread_mutex_unlock(&lock.value)
    }
    if Set(all.value).count != 1 { expect(Set(all.value).count, 1, "one publisher for all threads") }
  }
}
final class Box<Value>: @unchecked Sendable { var value: Value; init(_ value: Value) { self.value = value } }

/// Runs an asynchronous function to its end from a thread that is not one of Swift's.
func wait(_ body: @escaping @Sendable () async -> Void) {
  let done = Box(false), lock = Box(pthread_mutex_t()), signal = Box(pthread_cond_t())
  pthread_mutex_init(&lock.value, nil)
  pthread_cond_init(&signal.value, nil)
  Task.detached {
    await body()
    finish(done, lock, signal)
  }
  pthread_mutex_lock(&lock.value)
  while !done.value { pthread_cond_wait(&signal.value, &lock.value) }
  pthread_mutex_unlock(&lock.value)
}
private func finish(_ done: Box<Bool>, _ lock: Box<pthread_mutex_t>, _ signal: Box<pthread_cond_t>) {
  pthread_mutex_lock(&lock.value)
  done.value = true
  pthread_cond_signal(&signal.value)
  pthread_mutex_unlock(&lock.value)
}

func async() {
  wait {
    var values: [Int] = []
    for await value in [1, 2, 3].publisher.values { values.append(value) }
    expect(values, [1, 2, 3])
    do {
      for try await value in Record<Int, Trouble>(output: [4], completion: .failure(.two)).values { values.append(value) }
      expect(true, false, "it throws")
    } catch { expect(error as? Trouble, .two) }
    expect(values, [1, 2, 3, 4])

    let five = await Future<Int, Never> { $0(.success(5)) }.value
    expect(five, 5)
    let failing = Future<Int, Trouble> { $0(.failure(.one)) }
    do { _ = try await failing.value; expect(true, false) } catch { expect(error as? Trouble, .one) }

    // One value for each next(), and no more after the task is cancelled.
    let subject = CurrentValueSubject<Int, Never>(1)
    let task = Task { () -> [Int] in
      var all: [Int] = []
      for await value in subject.values {
        all.append(value)
        if value < 5 { subject.send(value + 1) } else { withUnsafeCurrentTask { $0?.cancel() } }
      }
      return all
    }
    let all = await task.value
    expect(all, [1, 2, 3, 4, 5])
    let first = await subject.values.first { $0 > 0 }
    expect(first, 5)
  }
}

// What the subjects have in common. tests/combine.py runs all but Bridges.swift on Linux too, without the runner.
import Combine

nonisolated(unsafe) var passed = 0, failed = 0

func expect<T: Equatable>(_ got: @autoclosure () throws -> T, _ want: T, _ what: String = "", line: Int = #line, file: String = #fileID) {
  do {
    let value = try got()
    if value == want { passed += 1; return }
    print("FAIL \(file):\(line) \(what): got \(value), not \(want)")
  } catch {
    print("FAIL \(file):\(line) \(what): threw \(error)")
  }
  failed += 1
}

enum Trouble: Error, Hashable, Codable { case one, two }

/// Writes down all that a publisher says. It asks for `first` values at once and for `more` after each.
final class Probe<Input, Failure: Error>: Subscriber {
  var events: [String] = [], first: Subscribers.Demand, more: Subscribers.Demand
  var subscription: Subscription?
  var onValue: ((Input) -> Void)?
  init(_ first: Subscribers.Demand = .unlimited, more: Subscribers.Demand = .none) { (self.first, self.more) = (first, more) }
  func receive(subscription: Subscription) {
    self.subscription = subscription
    events.append("subscribed")
    if first > 0 { subscription.request(first) }
  }
  func receive(_ input: Input) -> Subscribers.Demand {
    events.append("\(input)")
    onValue?(input)
    return more
  }
  func receive(completion: Subscribers.Completion<Failure>) {
    switch completion {
    case .finished: events.append("finished")
    case .failure(let error): events.append("failed \(error)")
    }
  }
  /// What was said since the last time.
  func said() -> String {
    defer { events = [] }
    return events.joined(separator: " ")
  }
}
extension Publisher {
  func probe(_ first: Subscribers.Demand = .unlimited, more: Subscribers.Demand = .none) -> Probe<Output, Failure> {
    let probe = Probe<Output, Failure>(first, more: more)
    subscribe(probe)
    return probe
  }
  /// All that is said at once, without the "subscribed".
  func all(_ first: Subscribers.Demand = .unlimited) -> String { String(probe(first).said().dropFirst(11)) }
}

/// Sends what it is told to, whatever was asked for, and writes down what it is asked.
final class Source<Output, Failure: Error>: Publisher {
  final class Link: Subscription {
    var log: [String] = [], send: ((Output) -> Subscribers.Demand)?, end: ((Subscribers.Completion<Failure>) -> Void)?
    func request(_ demand: Subscribers.Demand) { log.append(demand.description) }
    func cancel() { log.append("cancel"); send = nil; end = nil }
  }
  var links: [Link] = []
  func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
    let link = Link()
    link.send = { subscriber.receive($0) }
    link.end = { subscriber.receive(completion: $0) }
    links.append(link)
    subscriber.receive(subscription: link)
  }
  @discardableResult func send(_ value: Output) -> Subscribers.Demand { links.last!.send?(value) ?? .none }
  func end(_ completion: Subscribers.Completion<Failure> = .finished) { links.last!.end?(completion) }
  func log() -> String {
    defer { links.last?.log = [] }
    return links.last?.log.joined(separator: " ") ?? "nobody"
  }
}

/// A clock that runs when it is told to.
final class Clock: Scheduler {
  struct SchedulerTimeType: Strideable {
    var time: Int
    func distance(to other: SchedulerTimeType) -> Stride { Stride(other.time - time) }
    func advanced(by n: Stride) -> SchedulerTimeType { SchedulerTimeType(time: time + n.value) }
    struct Stride: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric, CustomStringConvertible {
      var value: Int
      init(_ value: Int) { self.value = value }
      init(integerLiteral value: Int) { self.value = value }
      init?<T: BinaryInteger>(exactly source: T) { value = Int(source) }
      var magnitude: Int { abs(value) }
      var description: String { "\(value)" }
      static func < (a: Stride, b: Stride) -> Bool { a.value < b.value }
      static func + (a: Stride, b: Stride) -> Stride { Stride(a.value + b.value) }
      static func - (a: Stride, b: Stride) -> Stride { Stride(a.value - b.value) }
      static func * (a: Stride, b: Stride) -> Stride { Stride(a.value * b.value) }
      static func *= (a: inout Stride, b: Stride) { a.value *= b.value }
      static func seconds(_ s: Int) -> Stride { Stride(s * 1000) }
      static func seconds(_ s: Double) -> Stride { Stride(Int(s * 1000)) }
      static func milliseconds(_ ms: Int) -> Stride { Stride(ms) }
      static func microseconds(_ us: Int) -> Stride { Stride(us / 1000) }
      static func nanoseconds(_ ns: Int) -> Stride { Stride(ns / 1_000_000) }
    }
  }
  typealias SchedulerOptions = Never
  private var tasks: [(id: Int, time: Int, interval: Int?, action: () -> Void)] = [], next = 0
  private(set) var now = SchedulerTimeType(time: 0)
  let minimumTolerance: SchedulerTimeType.Stride = 0
  var waiting: Int { tasks.count }

  @discardableResult private func add(_ time: Int, _ interval: Int?, _ action: @escaping () -> Void) -> Int {
    next += 1
    tasks.append((next, time, interval, action))
    return next
  }
  func schedule(options: Never?, _ action: @escaping () -> Void) { add(now.time, nil, action) }
  func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: Never?, _ action: @escaping () -> Void) {
    add(date.time, nil, action)
  }
  func schedule(
    after date: SchedulerTimeType, interval: SchedulerTimeType.Stride, tolerance: SchedulerTimeType.Stride, options: Never?, _ action: @escaping () -> Void
  ) -> Cancellable {
    let id = add(date.time, interval.value, action)
    return AnyCancellable { [weak self] in self?.tasks.removeAll { $0.id == id } }
  }
  func run(to time: Int? = nil) {
    let end = time ?? now.time
    while let index = tasks.indices.filter({ tasks[$0].time <= end }).min(by: { (tasks[$0].time, tasks[$0].id) < (tasks[$1].time, tasks[$1].id) }) {
      let task = tasks[index]
      now.time = Swift.max(now.time, task.time)
      if let interval = task.interval { tasks[index].time += interval } else { tasks.remove(at: index) }
      task.action()
    }
    now.time = end
  }
}

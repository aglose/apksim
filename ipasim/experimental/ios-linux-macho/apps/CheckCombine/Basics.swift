import Combine

private final class Holder { var value = 0; var text = ""; var log: [Int] = []; var logged = 0 { didSet { log.append(logged) } } }

func subscribers() {
  // Demand: unlimited stays, less than nothing is nothing.
  typealias Demand = Subscribers.Demand
  expect(Demand.max(2) + 3, .max(5))
  expect(Demand.max(2) - 3, .none)
  expect(Demand.max(2) - .max(1), .max(1))
  expect(Demand.unlimited - 1, .unlimited)
  expect(Demand.unlimited - .unlimited, .unlimited)
  expect(Demand.max(4) - .unlimited, .none)
  expect(Demand.max(4) + .unlimited, .unlimited)
  expect(Demand.max(3) * 4, .max(12))
  expect(Demand.max(3) * Int.max, .unlimited)
  expect(Demand.unlimited > 1_000_000, true)
  expect(Demand.unlimited == Int.max, false)
  expect(Demand.max(3) < .unlimited, true)
  expect(Demand.unlimited < .unlimited, false)
  expect(Demand.unlimited == .unlimited, true)
  expect(3 >= Demand.max(3), true)
  expect(Demand.max(3).max, 3)
  expect(Demand.unlimited.max, nil)
  expect("\(Demand.unlimited) \(Demand.max(3)) \(Demand.none)", "unlimited max(3) max(0)")
  expect(Set([Demand.none, .max(0), .unlimited]).count, 2)
  expect(MemoryLayout<Demand>.size, 8)

  typealias End = Subscribers.Completion<Trouble>
  expect(End.failure(.one) == .failure(.one), true)
  expect(End.failure(.one) == .finished, false)
  expect(Set([End.finished, .finished, .failure(.two)]).count, 2)

  // Sink
  var values: [Int] = [], ends = 0
  let subject = PassthroughSubject<Int, Trouble>()
  var sink: AnyCancellable? = subject.sink(receiveCompletion: { _ in ends += 1 }, receiveValue: { values.append($0) })
  subject.send(1)
  sink?.cancel()
  subject.send(2)
  expect(values, [1])
  sink = subject.sink(receiveCompletion: { _ in ends += 1 }, receiveValue: { values.append($0) })
  subject.send(3)
  sink = nil  // the last reference
  subject.send(4)
  expect(values, [1, 3])
  sink = subject.sink(receiveCompletion: { _ in ends += 1 }, receiveValue: { values.append($0) })
  subject.send(completion: .failure(.one))
  subject.send(5)
  expect(values, [1, 3])
  expect(ends, 1)

  // What a closure holds is let go at the end.
  weak var gone: Holder?
  do {
    let holder = Holder()
    gone = holder
    let subject = PassthroughSubject<Int, Never>()
    let sink = subject.sink { holder.value = $0 }
    subject.send(7)
    expect(holder.value, 7)
    subject.send(completion: .finished)
    _ = sink
  }
  expect(gone == nil, true, "sink lets go")

  // Assign
  let holder = Holder()
  let assign = [1, 2, 3].publisher.assign(to: \.logged, on: holder)
  expect(holder.log, [1, 2, 3])
  _ = assign
  let assigner = Subscribers.Assign(object: holder, keyPath: \Holder.value)
  expect(assigner.object === holder, true)
  Just(9).subscribe(assigner)
  expect(holder.value, 9)
  expect(assigner.object == nil, true, "assign lets go at the end")

  // AnyCancellable
  var cancelled = 0
  do {
    let one = AnyCancellable { cancelled += 1 }
    one.cancel()
    one.cancel()
    expect(cancelled, 1)
  }
  expect(cancelled, 1)
  var set = Set<AnyCancellable>(), list: [AnyCancellable] = []
  AnyCancellable { cancelled += 1 }.store(in: &set)
  AnyCancellable { cancelled += 1 }.store(in: &list)
  withExtendedLifetime((set, list)) { expect(cancelled, 1) }
  set = []
  list = []
  expect(cancelled, 3)
  let same = AnyCancellable {}
  expect(Set([same, same]).count, 1)

  // AnySubscriber
  let probe = Probe<Int, Never>(.max(2))
  let any = AnySubscriber(probe)
  expect(any.combineIdentifier == probe.combineIdentifier, true)
  (1...5).publisher.subscribe(AnySubscriber(any))
  expect(probe.said(), "subscribed 1 2")
  var said: [String] = []
  (1...5).publisher.subscribe(
    AnySubscriber<Int, Never>(
      receiveSubscription: { $0.request(.max(1)) }, receiveValue: { said.append("\($0)"); return $0 < 3 ? .max(1) : .none },
      receiveCompletion: { _ in said.append("end") }))
  expect(said, ["1", "2", "3"])
  let target = PassthroughSubject<Int, Never>(), heard = target.probe()
  Just(4).subscribe(AnySubscriber(target))
  expect(heard.said(), "subscribed 4 finished")

  expect(CombineIdentifier() == CombineIdentifier(), false)
  expect(CombineIdentifier(holder) == CombineIdentifier(holder), true)
  expect("\(Subscribers.Sink<Int, Never>(receiveCompletion: { _ in }, receiveValue: { _ in }))", "Sink")
  expect("\(Subscriptions.empty)", "Empty")
}

func sources() {
  expect(Just(1).all(), "1 finished")
  let just = Just(1).probe(.none)
  expect(just.said(), "subscribed")
  just.subscription?.request(.max(1))
  expect(just.said(), "1 finished")
  just.subscription?.request(.max(1))
  expect(just.said(), "")

  expect([1, 2, 3].publisher.all(), "1 2 3 finished")
  expect([1, 2, 3].publisher.all(.max(2)), "1 2")
  expect([1, 2, 3].publisher.all(.max(3)), "1 2 3 finished")
  expect([Int]().publisher.all(.none), "finished")
  let sequence = (1...).publisher.probe(.max(1))
  expect(sequence.said(), "subscribed 1")
  sequence.subscription?.request(.max(2))
  expect(sequence.said(), "2 3")
  sequence.onValue = { if $0 == 6 { sequence.subscription?.cancel() } }
  sequence.subscription?.request(.unlimited)
  expect(sequence.said(), "4 5 6")
  // Asking from inside does not go deeper: this would fill the stack.
  let deep = (1...100_000).publisher.probe(.max(1), more: .max(1))
  expect(deep.events.count, 100_002)

  expect(Optional(3).publisher.all(), "3 finished")
  expect(Int?.none.publisher.all(.none), "finished")
  expect(Result<Int, Trouble>.success(4).publisher.all(), "4 finished")
  expect(Result<Int, Trouble>.failure(.two).publisher.all(.none), "failed two")
  expect(Empty<Int, Never>().all(.none), "finished")
  expect(Empty<Int, Never>(completeImmediately: false).all(), "")
  expect(Fail<Int, Trouble>(error: .one).all(.none), "failed one")
  expect(Empty<Int, Never>() == Empty<Int, Never>(completeImmediately: false), false)

  var made = 0
  let deferred = Deferred { () -> Just<Int> in made += 1; return Just(made) }
  expect(made, 0)
  expect(deferred.all(), "1 finished")
  expect(deferred.all(), "2 finished")

  // Future: the work once, at once; the result for all, when they want it.
  var runs = 0, promise: Future<Int, Trouble>.Promise?
  let future = Future<Int, Trouble> { runs += 1; promise = $0 }
  expect(runs, 1)
  let first = future.probe(), second = future.probe(.none)
  expect(first.said(), "subscribed")
  promise?(.success(5))
  promise?(.success(6))
  expect(first.said(), "5 finished")
  expect(second.said(), "subscribed")
  second.subscription?.request(.max(1))
  expect(second.said(), "5 finished")
  expect(future.all(), "5 finished")
  expect(Future<Int, Trouble> { $0(.failure(.one)) }.all(.none), "failed one")
  expect(runs, 1)

  let record = Record<Int, Trouble> {
    $0.receive(1)
    $0.receive(2)
    $0.receive(completion: .failure(.two))
  }
  expect(record.all(), "1 2 failed two")
  expect(record.recording.output, [1, 2])
  expect(Record<Int, Never>(output: [], completion: .finished).all(), "finished")

  // The order in which a subscriber hears things, when it cancels at once.
  let quick = Just(1).probe(.none)
  quick.subscription?.cancel()
  quick.subscription?.request(.unlimited)
  expect(quick.said(), "subscribed")
}

func singles() {
  // These have types of their own.
  let just: Just<Int> = Just(2).map { $0 * 2 }
  expect(just.all(), "4 finished")
  let filtered: Int?.Publisher = Just(2).filter { $0 > 5 }
  expect(filtered.all(), "finished")
  let checked: Result<Int, Error>.Publisher = Just(2).tryMap { _ in throw Trouble.one }
  expect(checked.all(), "failed one")
  let several: Publishers.Sequence<[Int], Never> = Just(2).append(3, 4).prepend([1])
  expect(several.all(), "1 2 3 4 finished")
  expect(Just(2).contains(2) == Just(true), true)
  expect(Just(2).collect().all(), "[2] finished")
  expect(Just(2).output(at: 1).all(), "finished")
  expect(Just(2).output(in: 0...3).all(), "2 finished")
  expect(Just(2).dropFirst(0).all(), "2 finished")
  expect(Just(2).scan(10, +).all(), "12 finished")
  expect(Just(2).setFailureType(to: Trouble.self).all(), "2 finished")
  expect(Just(2).count().all(), "1 finished")
  expect(Optional(2).publisher.map { $0 + 1 }.all(), "3 finished")
  expect(Int?.none.publisher.replaceEmpty(with: 8).all(), "8 finished")
  expect(Int?.none.publisher.count().all(), "0 finished")
  expect(Optional(2).publisher.first { $0 == 3 }.all(), "finished")
  expect(Result<Int, Trouble>.failure(.one).publisher.replaceError(with: 1).all(), "1 finished")
  expect(Result<Int, Trouble>.failure(.one).publisher.mapError { _ in Trouble.two }.all(), "failed two")
  expect(Result<Int, Trouble>.success(1).publisher.tryMap { _ -> Int in throw Trouble.two }.all(), "failed two")

  let numbers = [3, 1, 1, 2].publisher
  expect(numbers.map { $0 * 2 }.all(), "6 2 2 4 finished")
  expect(numbers.removeDuplicates().all(), "3 1 2 finished")
  expect(numbers.max().all(), "3 finished")
  expect(numbers.min().all(), "1 finished")
  expect(numbers.first().all(), "3 finished")
  expect(numbers.last().all(), "2 finished")
  expect(numbers.count().all(), "4 finished")
  expect(numbers.collect().all(), "[3, 1, 1, 2] finished")
  expect(numbers.scan(0, +).all(), "3 4 5 7 finished")
  expect(numbers.reduce(0, +).all(), "7 finished")
  expect(numbers.dropFirst(2).all(), "1 2 finished")
  expect(numbers.drop { $0 != 1 }.all(), "1 1 2 finished")
  expect(numbers.prefix(2).all(), "3 1 finished")
  expect(numbers.prefix { $0 > 2 }.all(), "3 finished")
  expect(numbers.output(in: 1..<3).all(), "1 1 finished")
  expect(numbers.output(at: 9).all(), "finished")
  expect(numbers.append(7).prepend(0).all(), "0 3 1 1 2 7 finished")
  expect(numbers.tryAllSatisfy { _ in throw Trouble.one }.all(), "failed one")
  // The documentation says that what comes out are optionals still.
  expect([1, nil, 3].publisher.replaceNil(with: 0).all(), "Optional(1) Optional(0) Optional(3) finished")
  expect(numbers == [3, 1, 1, 2].publisher, true)
}

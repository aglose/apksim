// What needs Objective-C or lies between Combine and Foundation or Dispatch. Only the app has it, not tests/combine.py.
import Combine
import Dispatch
import Foundation

private class Model: NSObject, ObservableObject {
  var before: (Int8, String) = (1, "x")
  @Published var name = "a"
  @objc dynamic var observed = 0
}
private final class Special<Element>: Model { @Published var items: [Element] = []; @objc dynamic var text = "t" }
private final class Queue: OperationQueue, ObservableObject, @unchecked Sendable { @Published var state = 1 }

extension NSLock { fileprivate func held<T>(_ body: () -> T) -> T { lock(); defer { unlock() }; return body() } }

/// Runs the main run loop until something is so, for ten seconds at most.
private func until(line: Int = #line, _ done: () -> Bool) {
  let end = Date(timeIntervalSinceNow: 10)
  while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  expect(done(), true, "in time", line: line)
}

func objectiveCObjects() {
  let model = Special<String>()
  var changes = 0
  let sink = model.objectWillChange.sink { changes += 1 }
  model.items.append("x")
  model.name = "b"
  expect(changes, 2, "a generic class below one of NSObject's")
  expect(model.before.1 + model.name + model.items[0], "xbx")

  // The fields of a class of Swift's come after those of Foundation's.
  let queue = Queue()
  let states = queue.objectWillChange.sink { changes += 1 }
  queue.state = 2
  expect(changes, 3)

  // Key-value observing, by a key path
  let observed = model.publisher(for: \.observed).probe()
  model.observed = 5
  expect(observed.said(), "subscribed 0 5")
  observed.subscription?.cancel()
  model.observed = 6
  expect(observed.said(), "")
  let text = model.publisher(for: \.text, options: [.new]).probe()
  model.text = "u"
  expect(text.said(), "subscribed u")
  text.subscription?.cancel()
  var hits = 0
  let voids = model.publisher(for: \.observed, options: .new).didChange().sink { hits += 1 }
  model.observed = 7
  expect(hits, 1)
  expect(model.publisher(for: \.observed) == model.publisher(for: \.observed), true)

  // Cancellables in an object of its own: it goes, and they end.
  final class Screen: NSObject {
    let model: Model
    var bag = Set<AnyCancellable>(), last = ""
    init(_ model: Model) {
      self.model = model
      super.init()
      model.$name.dropFirst().sink { [weak self] in self?.last = $0 }.store(in: &bag)
    }
  }
  weak var gone: Screen?
  do {
    let screen = Screen(model)
    gone = screen
    model.name = "c"
    expect(screen.last, "c")
  }
  expect(gone == nil, true)
  model.name = "d"
  _ = (sink, states, voids)
}

func bridges() {
  let name = Notification.Name("CheckCombine"), center = NotificationCenter.default, sender = NSObject()
  let notes = center.publisher(for: name, object: sender).map { $0.userInfo?["n"] as? Int ?? 0 }.probe()
  center.post(name: name, object: sender, userInfo: ["n": 1])
  center.post(name: name, object: nil, userInfo: ["n": 2])
  center.post(name: name, object: sender, userInfo: ["n": 3])
  notes.subscription?.cancel()
  center.post(name: name, object: sender, userInfo: ["n": 4])
  expect(notes.said(), "subscribed 1 3")
  expect(center.publisher(for: name) == center.publisher(for: name), true)

  // Coders
  struct Pair: Codable, Equatable { var a = 1, b = "x" }
  var pair: Pair?
  _ = Just(Pair()).encode(encoder: JSONEncoder()).decode(type: Pair.self, decoder: JSONDecoder()).sink(receiveCompletion: { _ in }, receiveValue: { pair = $0 })
  expect(pair, Pair())
  pair = nil
  _ = Just(Pair()).encode(encoder: PropertyListEncoder()).decode(type: Pair.self, decoder: PropertyListDecoder())
    .sink(receiveCompletion: { _ in }, receiveValue: { pair = $0 })
  expect(pair, Pair())

  // Schedulers: on the right thread, in order, and at the time.
  func check<S: Scheduler>(_ what: String, _ scheduler: S, onMain: Bool, ticking: Int = 3) {
    var values: [Int] = [], threads = Set<Bool>(), ended = false
    let lock = NSLock()
    let sink = (1...20).publisher.receive(on: scheduler).sink { _ in lock.held { ended = true } } receiveValue: { n in
      lock.held { values.append(n); threads.insert(Thread.isMainThread) }
    }
    if onMain { expect(values, [], "\(what) is asynchronous") }
    until { lock.held { ended } }
    expect(values, Array(1...20), what)
    expect(threads, [onMain], what)
    ended = false
    let start = Date()
    let late = Just(1).delay(for: .milliseconds(80), scheduler: scheduler).sink { _ in lock.held { ended = true } }
    until { lock.held { ended } }
    expect(Date().timeIntervalSince(start) >= 0.079, true, "\(what) waits")
    var ticks = 0
    let timer = scheduler.schedule(after: scheduler.now.advanced(by: .milliseconds(10)), interval: .milliseconds(10)) { lock.held { ticks += 1 } }
    until { lock.held { ticks >= ticking } }
    timer.cancel()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    let then = lock.held { ticks }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    expect(lock.held { ticks }, then, "\(what) stops")
    _ = (sink, late)
  }
  check("main queue", DispatchQueue.main, onMain: true)
  check("queue", DispatchQueue(label: "own"), onMain: false)
  check("run loop", RunLoop.main, onMain: true)
  check("main operation queue", OperationQueue.main, onMain: true, ticking: 1)  // it does a repeated action once, in Apple's own source too
  let one = OperationQueue()
  one.maxConcurrentOperationCount = 1
  check("operation queue", one, onMain: false, ticking: 1)

  var typed: [String] = []
  let typing = PassthroughSubject<String, Never>()
  let search = typing.debounce(for: .seconds(0.1), scheduler: RunLoop.main).removeDuplicates().sink { typed.append($0) }
  for text in ["a", "ab", "abc"] { typing.send(text) }
  until { !typed.isEmpty }
  expect(typed, ["abc"])

  // Timers
  var dates: [Date] = []
  var timer: AnyCancellable? = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect().sink { dates.append($0) }
  until { dates.count >= 3 }
  timer?.cancel()
  timer = nil
  let count = dates.count
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
  expect(dates.count, count)
  expect(dates[1] > dates[0], true)
  let still = Timer.publish(every: 0.01, on: .main, in: .default)
  let nothing = still.sink { _ in expect(true, false, "before connect()") }
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
  _ = nothing

  // Transfers
  let file = FileManager.default.temporaryDirectory.appendingPathComponent("combine.txt")
  try? Data("hello".utf8).write(to: file)
  var body = "", ends = 0, problem: URLError?
  let load = URLSession.shared.dataTaskPublisher(for: file).map { String(decoding: $0.data, as: UTF8.self) }.receive(on: DispatchQueue.main)
    .sink { if case .failure(let e) = $0 { problem = e }; ends += 1 } receiveValue: { body = $0 }
  until { ends == 1 }
  expect(body, "hello")
  expect(problem == nil, true)
  let fails = URLSession.shared.dataTaskPublisher(for: URLRequest(url: file.appendingPathExtension("none"))).receive(on: DispatchQueue.main)
    .sink { if case .failure(let e) = $0 { problem = e }; ends += 1 } receiveValue: { _ in }
  until { ends == 2 }
  expect(problem != nil, true)
  // On the main queue: a file can have been read before the next line cancels, and then its end has been said rightly.
  let left = URLSession.shared.dataTaskPublisher(for: file).receive(on: DispatchQueue.main).sink { _ in ends += 10 } receiveValue: { _ in }
  left.cancel()
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
  expect(ends, 2)
  _ = (search, load, fails)
}

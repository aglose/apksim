// Swift's concurrency inside an ordinary app: the main actor is the app's main run loop, everything else the queues' threads.
import UIKit
import Observation
import Synchronization

nonisolated(unsafe) var passed = 0, failed = 0
@MainActor func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; Swift.print("FAIL main.swift:\(line): got \(got), not \(want)") }
}

struct Oops: Error, Equatable { var n: Int }
func double(_ n: Int) async -> Int { await Task.yield(); return n * 2 }
func fail(_ n: Int) async throws -> Int { try await Task.sleep(for: .milliseconds(1)); throw Oops(n: n) }
func isMain() -> Bool { pthread_main_np() != 0 }

actor Bank {
  private var balance = 0, log: [String] = []
  func add(_ n: Int) { balance += n }
  func addLater(_ n: Int) async { let before = balance; await Task.yield(); log.append("\(before <= balance)"); balance += n }
  var total: Int { balance }
  nonisolated let name = "bank"
  nonisolated var onMain: Bool { isMain() }
  func whereAmI() -> Bool { isMain() }
}
@globalActor actor Disk { static let shared = Disk() }
@Disk var writes = 0
@Disk func write() -> Int { writes += 1; return writes }

final class SerialQueue: SerialExecutor {
  let queue = DispatchQueueBox()
  func enqueue(_ job: consuming ExecutorJob) { let j = UnownedJob(job), me = asUnownedSerialExecutor(); queue.run { j.runSynchronously(on: me) } }
  func checkIsolated() {}
}
final class DispatchQueueBox: @unchecked Sendable {
  nonisolated(unsafe) let queue = make_queue("own")!
  let count = Atomic<Int>(0)
  func run(_ f: @escaping @Sendable () -> Void) { count.add(1, ordering: .relaxed); on_queue(queue, f) }
}
actor OnQueue { let executor = SerialQueue(); nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }
  var n = 0; func bump() -> Int { n += 1; return n } }

enum Trace { @TaskLocal static var id = "none" }
@Observable final class Model { var count = 0; var name = "a"; @ObservationIgnored var hidden = 0 }
struct Countdown: AsyncSequence { let from: Int
  struct Iterator: AsyncIteratorProtocol { var n: Int; mutating func next() async throws -> Int? { if n == -1 { throw Oops(n: -1) }; await Task.yield(); n -= 1; return n < 0 ? nil : n } }
  func makeAsyncIterator() -> Iterator { Iterator(n: from) } }

@MainActor func functions() async {
  expect(await double(21), 42)
  async let a = double(1), b = double(2), c = double(3)
  expect(await [a, b, c], [2, 4, 6]); expect(isMain(), true)
  do { _ = try await fail(3); expect("no error", "") } catch { expect(error as? Oops, Oops(n: 3)) }
  var sum = 0; for n in 1...200 { sum += await double(n) }; expect(sum, 40200)
  func deep(_ n: Int) async -> Int { n == 0 ? 0 : await deep(n - 1) + 1 }; expect(await deep(5000), 5000)
  let v = await withCheckedContinuation { c in on_thread_after(5) { c.resume(returning: isMain()) } }
  expect(v, false); expect(isMain(), true)
  let t: Result<Int, any Error> = await Task { try await withCheckedThrowingContinuation { $0.resume(throwing: Oops(n: 9)) } }.result
  if case .failure(let e as Oops) = t { expect(e.n, 9) } else { expect("\(t)", "failure") }
}

@MainActor func actors() async {
  let bank = Bank()
  await withTaskGroup(of: Void.self) { g in for i in 1...500 { g.addTask { await bank.add(i) }; if i % 5 == 0 { g.addTask { await bank.addLater(1) } } } }
  expect(await bank.total, 125250 + 100); expect(bank.name, "bank"); expect(bank.onMain, true); expect(await bank.whereAmI(), false)
  expect(await write(), 1); expect(await write(), 2)
  let own = OnQueue(); for _ in 0..<10 { _ = await own.bump() }; expect(await own.bump(), 11); expect(own.executor.queue.count.load(ordering: .relaxed) >= 11, true)
  let detached = await Task.detached { (isMain(), await MainActor.run { isMain() }) }.value; expect(detached.0, false); expect(detached.1, true)
  func sure() { MainActor.assumeIsolated { expect(isMain(), true) } }; sure()
}

@MainActor func groups() async {
  let squares = await withTaskGroup(of: (Int, Int).self, returning: [Int: Int].self) { g in
    for i in 0..<50 { g.addTask { (i, await double(i)) } }; var d: [Int: Int] = [:]; for await (k, v) in g { d[k] = v }; return d }
  expect(squares.count, 50); expect(squares[7], 14)
  do { _ = try await withThrowingTaskGroup(of: Int.self) { g in for i in 0..<5 { g.addTask { if i == 3 { return try await fail(i) }; try await Task.sleep(for: .seconds(60)); return i } }; return try await g.reduce(0, +) }
    expect("no error", "") } catch { expect(error as? Oops, Oops(n: 3)) }
  let count = Atomic<Int>(0)
  await withDiscardingTaskGroup { g in for _ in 0..<40 { g.addTask { count.add(1, ordering: .relaxed) } } }; expect(count.load(ordering: .relaxed), 40)
}

@MainActor func cancelling() async {
  let started = ContinuousClock.now
  let t = Task { do { try await Task.sleep(for: .seconds(60)); return "slept" } catch is CancellationError { return "cancelled \(Task.isCancelled)" } }
  try? await Task.sleep(for: .milliseconds(5)); t.cancel(); expect(try! await t.value, "cancelled true")
  let told = Mutex(false)
  let h = Task { await withTaskCancellationHandler { while !Task.isCancelled { await Task.yield() } } onCancel: { told.withLock { $0 = true } } }
  await Task.yield(); h.cancel(); await h.value; expect(told.withLock { $0 }, true); expect(ContinuousClock.now - started < .seconds(20), true)
  let slept = try! await SuspendingClock().measure { try await Task.sleep(for: .milliseconds(30)) }; expect(slept >= .milliseconds(30) && slept < .seconds(10), true)
  try! await Task.sleep(until: .now + .milliseconds(10), clock: .continuous); try! await Task.sleep(nanoseconds: 1_000_000); expect(isMain(), true)
}

@MainActor func streams() async {
  let s = AsyncStream<Int> { c in for i in 0..<5 { on_thread { c.yield(i); if i == 4 { on_thread_after(20) { c.finish() } } } } }
  var got: [Int] = []; for await n in s { got.append(n) }; expect(got.sorted(), [0, 1, 2, 3, 4])
  let (stream, out) = AsyncThrowingStream.makeStream(of: String.self); out.yield("a"); out.yield("b"); out.finish(throwing: Oops(n: 1))
  var text = ""; do { for try await x in stream.map({ $0 + "!" }) { text += x } } catch { text += "\(error)" }; expect(text, "a!b!Oops(n: 1)")
  var n: [Int] = []; do { for try await x in Countdown(from: 6).filter({ $0 % 2 == 0 }).prefix(2) { n.append(x) } } catch { n.append(99) }; expect(n, [4, 2])
  expect(try! await Countdown(from: 5).reduce(0, +), 10)
}

@MainActor func locals() async {
  expect(Trace.id, "none")
  await Trace.$id.withValue("outer") { expect(Trace.id, "outer"); async let inner = Trace.id; expect(await inner, "outer"); expect(await Task { Trace.id }.value, "outer"); expect(await Task.detached { Trace.id }.value, "none") }
  expect(await Task(priority: .background) { Task.currentPriority.rawValue <= TaskPriority.userInitiated.rawValue }.value, true)
  let m = Mutex([Int]()); await withTaskGroup(of: Void.self) { g in for i in 0..<100 { g.addTask { m.withLock { $0.append(i) } } } }; expect(m.withLock { $0.count }, 100)
  let model = Model(), hits = Mutex(0); withObservationTracking { _ = model.count } onChange: { hits.withLock { $0 += 1 } }
  model.name = "b"; model.hidden = 1; expect(hits.withLock { $0 }, 0); model.count = 1; model.count = 2; expect(hits.withLock { $0 }, 1)
}

/// The main queue's blocks, the run loop's timers and the main actor's jobs take turns, and a view may be changed from a task.
@MainActor func mainLoop(_ window: UIWindow) async {
  var order: [String] = []
  await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
    on_main { order.append("queue") }
    Task { order.append("task"); on_main { order.append("last"); c.resume() } } }
  expect(order, ["queue", "task", "last"])
  let color = await Task.detached { await window.rootViewController?.view.backgroundColor }.value; expect(color!.isEqual(UIColor.red), true)
}

final class AppDelegate: UIResponder {  // what it answers to is enough for UIKit, and the same for every SDK
  var window: UIWindow?
  @objc func applicationDidFinishLaunching(_ a: UIApplication) {
    let w: UIWindow! = UIWindow(frame: UIScreen.main.bounds), c: UIViewController! = UIViewController(); c.view.backgroundColor = .red; w.rootViewController = c; w.makeKeyAndVisible(); window = w
    Task { @MainActor in
      for (name, run) in [("functions", functions), ("actors", actors), ("groups", groups), ("cancelling", cancelling), ("streams", streams), ("locals", locals), ("main loop", { await mainLoop(w) })] as [(String, @MainActor () async -> Void)] {
        let before = failed; await run(); Swift.print("\(failed == before ? "PASS" : "FAIL") \(name)")
      }
      Swift.print("DONE \(passed + failed) checks, \(failed) failed"); exit(0)
    }
  }
}
_ = run_app("CheckSwiftAsync.AppDelegate")

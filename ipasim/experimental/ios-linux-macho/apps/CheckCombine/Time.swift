import Combine

func time() {
  let clock = Clock(), subject = PassthroughSubject<Int, Trouble>()

  let received = subject.receive(on: clock).probe()
  subject.send(1); subject.send(2)
  expect(received.said(), "subscribed", "the subscription does not wait")
  clock.run()
  expect(received.said(), "1 2")
  subject.send(3)
  received.subscription?.cancel()
  clock.run()
  expect(received.said(), "")
  expect([1, 2, 3].publisher.receive(on: ImmediateScheduler.shared).all(.max(2)), "1 2")

  let delayed = subject.delay(for: .milliseconds(100), scheduler: clock).probe()
  subject.send(1)
  clock.run(to: clock.now.time + 50)
  subject.send(2)
  expect(delayed.said(), "subscribed")
  clock.run(to: clock.now.time + 50)
  expect(delayed.said(), "1")
  clock.run(to: clock.now.time + 50)
  expect(delayed.said(), "2")
  delayed.subscription?.cancel()

  let source = Source<Int, Trouble>()
  let asked = source.subscribe(on: clock).probe()
  expect(source.log(), "nobody")
  clock.run()
  expect(asked.said(), "subscribed")
  expect(source.log(), "unlimited")
  source.send(1)
  expect(asked.said(), "1")
  asked.subscription?.cancel()
  expect(source.log(), "")
  clock.run()
  expect(source.log(), "cancel")

  // Debounce
  let quiet = subject.debounce(for: .milliseconds(100), scheduler: clock).probe()
  subject.send(1)
  clock.run(to: clock.now.time + 60)
  subject.send(2)
  clock.run(to: clock.now.time + 60)
  expect(quiet.said(), "subscribed")
  clock.run(to: clock.now.time + 40)
  expect(quiet.said(), "2")
  subject.send(3)
  quiet.subscription?.cancel()
  clock.run(to: clock.now.time + 200)
  expect(quiet.said(), "")

  // Throttle: the first at once
  func throttled(latest: Bool) -> String {
    let probe = subject.throttle(for: 100, scheduler: clock, latest: latest).probe()
    for n in 1...7 {
      subject.send(n)
      clock.run(to: clock.now.time + 30)
    }
    clock.run(to: clock.now.time + 300)
    probe.subscription?.cancel()
    return probe.said()
  }
  expect(throttled(latest: true), "subscribed 1 4 7")
  expect(throttled(latest: false), "subscribed 1 2 5")

  // Timeout
  let timed = subject.timeout(100, scheduler: clock).probe()
  clock.run(to: clock.now.time + 90)
  subject.send(1)
  clock.run(to: clock.now.time + 90)
  expect(timed.said(), "subscribed 1")
  clock.run(to: clock.now.time + 10)
  expect(timed.said(), "finished")
  let strict = subject.timeout(100, scheduler: clock, customError: { .two }).probe()
  clock.run(to: clock.now.time + 100)
  expect(strict.said(), "subscribed failed two")

  let measured = subject.measureInterval(using: clock).probe()
  clock.run(to: clock.now.time + 20)
  subject.send(1)
  clock.run(to: clock.now.time + 30)
  subject.send(1)
  expect(measured.said(), "subscribed 20 30")
  measured.subscription?.cancel()

  // Groups
  let grouped = subject.collect(.byTime(clock, 100)).probe()
  subject.send(1); subject.send(2)
  expect(grouped.said(), "subscribed")
  clock.run(to: clock.now.time + 100)
  expect(grouped.said(), "[1, 2]")
  clock.run(to: clock.now.time + 100)
  subject.send(3)
  expect(grouped.said(), "")
  grouped.subscription?.cancel()
  expect(clock.waiting, 0, "the timer is stopped")
  let counted = subject.collect(.byTimeOrCount(clock, 100, 2)).probe()
  subject.send(1); subject.send(2); subject.send(3)
  expect(counted.said(), "subscribed [1, 2]")
  clock.run(to: clock.now.time + 100)
  expect(counted.said(), "[3]")
  subject.send(4)
  subject.send(completion: .finished)
  expect(counted.said(), "[4] finished")
  expect(clock.waiting, 0)

  let immediate = ImmediateScheduler.shared
  expect(immediate.now.distance(to: immediate.now) == 0, true)
  var done = false
  immediate.schedule(after: immediate.now.advanced(by: .seconds(5))) { done = true }
  expect(done, true)
}

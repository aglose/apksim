import Combine

func subjectsOfCombine() {
  let subject = PassthroughSubject<Int, Trouble>()
  subject.send(0)
  let all = subject.probe(), two = subject.probe(.max(2))
  for n in 1...3 { subject.send(n) }
  expect(all.said(), "subscribed 1 2 3")
  expect(two.said(), "subscribed 1 2")
  two.subscription?.request(.max(1))
  subject.send(4)
  expect(two.said(), "4", "what nobody asked for is lost")
  subject.send(completion: .failure(.two))
  subject.send(5)
  expect(all.said(), "4 failed two")
  expect(subject.all(.none), "failed two", "for one that comes too late")

  let current = CurrentValueSubject<Int, Never>(1)
  let early = current.probe(), slow = current.probe(.none)
  current.send(2)
  current.value = 3
  expect(current.value, 3)
  expect(early.said(), "subscribed 1 2 3")
  expect(slow.said(), "subscribed")
  slow.subscription?.request(.max(1))
  expect(slow.said(), "3", "the last one, once")
  slow.subscription?.request(.max(1))
  expect(slow.said(), "")
  current.send(4)
  expect(slow.said(), "4")
  early.subscription?.cancel()
  current.send(completion: .finished)
  current.send(5)
  expect(current.value, 4)
  expect(slow.said(), "finished")
  expect(early.said(), "4")

  // In the order in which they came, and with subscribers that come and go meanwhile.
  var order: [String] = [], later: AnyCancellable?
  let busy = PassthroughSubject<Int, Never>()
  var first: AnyCancellable?
  first = busy.sink { order.append("a\($0)"); if $0 == 1 { later = busy.sink { order.append("c\($0)") } }; if $0 == 2 { first?.cancel() } }
  let second = busy.sink { order.append("b\($0)") }
  for n in 1...3 { busy.send(n) }
  expect(order, ["a1", "b1", "a2", "b2", "c2", "b3", "c3"])
  _ = (second, later)

  // Sending from inside goes deeper, as a call does.
  var nested: [Int] = []
  let inside = PassthroughSubject<Int, Never>()
  let sink = inside.sink { nested.append($0); if $0 < 3 { inside.send($0 + 1) }; nested.append(-$0) }
  inside.send(1)
  expect(nested, [1, 2, 3, -3, -2, -1])
  _ = sink

  // Many that leave
  var many = Set<AnyCancellable>(), count = 0
  for _ in 0..<1000 { inside.sink { _ in count += 1 }.store(in: &many) }
  for _ in 0..<900 { many.removeFirst().cancel() }
  withExtendedLifetime(many) { inside.send(9) }
  expect(count, 100)

  // Something above a subject
  let source = Source<Int, Trouble>(), relay = PassthroughSubject<Int, Trouble>()
  let link = source.subscribe(relay)
  expect(source.log(), "", "nobody wants anything")
  let probe = relay.probe()
  expect(source.log(), "unlimited")
  source.send(1)
  link.cancel()
  expect(source.log(), "cancel")
  expect(probe.said(), "subscribed 1")
  let shot = PassthroughSubject<Void, Never>()
  var shots = 0
  let counter = shot.sink { shots += 1 }
  shot.send()
  expect(shots, 1)
  _ = counter
}

func sharing() {
  var made = 0
  let numbers = [1, 2].publisher.map { n -> Int in made += 1; return n }
  // Multicast: nothing before connect(), then the same for all.
  let cast = numbers.eraseToAnyPublisher().map { n -> Int in made += 1; return n * 2 }.multicast { PassthroughSubject() }
  made = 0
  let a = cast.probe(), b = cast.probe()
  expect(a.said(), "subscribed")
  let connection = cast.connect()
  expect(a.said() + ", " + b.said(), "2 4 finished, subscribed 2 4 finished")
  expect(made, 2)
  connection.cancel()

  let source = Source<Int, Trouble>()
  let shared = source.share()
  expect(source.links.count, 0)
  let c = shared.probe(), d = shared.probe()
  expect(source.links.count, 1)
  expect(source.log(), "unlimited")
  source.send(1)
  expect(c.said() + ", " + d.said(), "subscribed 1, subscribed 1")
  c.subscription?.cancel()
  expect(source.log(), "")
  d.subscription?.cancel()
  expect(source.log(), "cancel", "when the last one leaves")
  let e = shared.probe()
  expect(source.links.count, 2, "and again for a new one")
  source.end()
  expect(e.said(), "subscribed finished")
  expect(shared == shared, true)
  expect(shared == source.share(), false)

  let subject = PassthroughSubject<Int, Never>()
  let connectable = subject.makeConnectable()
  let f = connectable.probe()
  subject.send(1)
  let live = connectable.connect()
  subject.send(2)
  live.cancel()
  subject.send(3)
  expect(f.said(), "subscribed 2")
  expect(stream(1, 2).makeConnectable().autoconnect().all(), "1 2 finished")
}
private func stream(_ values: Int...) -> AnyPublisher<Int, Never> { AnyPublisher(values.publisher) }

func printing() {
  final class Lines: TextOutputStream { var text = ""; func write(_ string: String) { text += string } }
  let lines = Lines()
  _ = [1, 2].publisher.print("Log", to: lines).all()
  expect(lines.text, "Log: receive subscription: ([1, 2])\nLog: request unlimited\nLog: receive value: (1)\nLog: receive value: (2)\nLog: receive finished\n")
  lines.text = ""
  let probe = PassthroughSubject<Int, Trouble>().print("", to: lines).probe(.max(3))
  probe.subscription?.cancel()
  expect(lines.text, "receive subscription: (PassthroughSubject)\nrequest max: (3)\nreceive cancel\n")

  // The order is that of the example in the documentation.
  var events: [String] = []
  func watch<P: Publisher>(_ publisher: P) -> Publishers.HandleEvents<P> {
    publisher.handleEvents(
      receiveSubscription: { _ in events.append("subscription") }, receiveOutput: { events.append("\($0)") },
      receiveCompletion: { _ in events.append("completion") }, receiveCancel: { events.append("cancel") }, receiveRequest: { events.append("\($0)") })
  }
  expect(watch([1, 2].publisher).all(), "1 2 finished")
  expect(events, ["unlimited", "subscription", "1", "2", "completion"])
  events = []
  let watched = watch([1, 2].publisher).probe(.max(1))
  watched.subscription?.cancel()
  watched.subscription?.cancel()
  expect(events, ["max(1)", "subscription", "1", "cancel"])
  expect([1].publisher.breakpointOnError().all(), "1 finished")
}

import Combine

private final class Token {}

/// Runs what `make` builds upon a publisher that holds a token, ends it in one of three ways, and looks whether the token has gone.
private func letsGo<P: Publisher>(_ name: String, _ make: (AnyPublisher<Int, Trouble>) -> P) {
  for way in ["cancelled", "finished", "failed"] {
    weak var token: Token?
    let clock = Clock()
    do {
      let held = Token(), subject = PassthroughSubject<Int, Trouble>()
      token = held
      let source = subject.map { n in withExtendedLifetime(held) { n } }.eraseToAnyPublisher()
      let sink = make(source).sink(receiveCompletion: { _ in _ = held }, receiveValue: { _ in _ = held })
      subject.send(1)
      subject.send(2)
      switch way {
      case "cancelled": sink.cancel()
      case "finished": subject.send(completion: .finished)
      default: subject.send(completion: .failure(.one))
      }
      withExtendedLifetime((sink, clock)) {}
    }
    expect(token == nil, true, "\(name) \(way)")
  }
}

func memory() {
  let now = ImmediateScheduler.shared, other = PassthroughSubject<Int, Trouble>()
  letsGo("map") { $0.map { $0 }.tryMap { $0 }.mapError { $0 } }
  letsGo("reduce") { $0.reduce(0, +) }
  letsGo("collect") { $0.collect(3) }
  letsGo("prefix") { $0.prefix(1) }
  letsGo("replaceError") { $0.replaceError(with: 1).replaceEmpty(with: 2) }
  letsGo("merge") { $0.merge(with: other) }
  letsGo("mergeMany") { Publishers.MergeMany($0, $0) }
  letsGo("combineLatest") { $0.combineLatest($0, $0) }
  letsGo("zip") { $0.zip(other) }
  letsGo("flatMap") { source in source.flatMap(maxPublishers: .max(1)) { _ in source } }
  letsGo("switchToLatest") { source in source.map { _ in source }.switchToLatest() }
  letsGo("append") { $0.append($0) }
  letsGo("catch") { source in source.catch { _ in Just(1) } }
  letsGo("retry") { $0.first().retry(1) }
  letsGo("drop") { $0.drop(untilOutputFrom: other) }
  letsGo("prefixUntil") { $0.prefix(untilOutputFrom: other) }
  letsGo("receive") { $0.receive(on: now).subscribe(on: now).delay(for: 1, scheduler: now) }
  letsGo("debounce") { $0.debounce(for: 1, scheduler: now) }
  letsGo("throttle") { $0.throttle(for: 1, scheduler: now, latest: true) }
  letsGo("measure") { $0.measureInterval(using: now) }
  letsGo("buffer") { $0.buffer(size: 1, prefetch: .keepFull, whenFull: .dropOldest) }
  letsGo("share") { $0.share() }
  letsGo("multicast") { $0.multicast(subject: PassthroughSubject()).autoconnect() }
  letsGo("handleEvents") { $0.handleEvents(receiveOutput: { _ in }).print("", to: Nowhere()) }
}
private struct Nowhere: TextOutputStream { mutating func write(_ string: String) {} }

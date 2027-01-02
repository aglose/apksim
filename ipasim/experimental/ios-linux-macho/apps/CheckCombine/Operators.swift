import Combine

private struct Point { var x = 1, y = 2, z = 3 }
private struct Coder: TopLevelEncoder, TopLevelDecoder {
  func encode<T: Encodable>(_ value: T) throws -> String { "<\(value)>" }
  func decode<T: Decodable>(_ type: T.Type, from: String) throws -> T {
    guard let value = Int(from) as? T else { throw Trouble.two }
    return value
  }
}
/// The operators of Publisher, and not those of the types that have their own.
private func stream(_ values: Int...) -> AnyPublisher<Int, Never> { AnyPublisher(values.publisher) }
private func failing(_ values: Int...) -> AnyPublisher<Int, Trouble> {
  AnyPublisher(Record(output: values, completion: .failure(Trouble.one)))
}

func operators() {
  expect(stream(1, 2).map { $0 * 2 }.map { "\($0)!" }.all(), "2! 4! finished")
  expect(stream(1, 2, 3).tryMap { if $0 == 3 { throw Trouble.two } else { return $0 } }.all(), "1 2 failed two")
  expect(failing(1).mapError { _ in Trouble.two }.all(), "1 failed two")
  expect(stream(1).setFailureType(to: Trouble.self).all(), "1 finished")
  expect(Just(Point()).eraseToAnyPublisher().map(\.x, \.y).all(), "(1, 2) finished")
  expect(Just(Point()).eraseToAnyPublisher().map(\.x, \.y, \.z).all(), "(1, 2, 3) finished")
  expect(Just(Point()).eraseToAnyPublisher().map(\.z).all(), "3 finished")
  expect([1, nil].publisher.eraseToAnyPublisher().replaceNil(with: 5).all(), "1 5 finished")
  expect(stream(1, 2).encode(encoder: Coder()).all(), "<1> <2> finished")
  expect(["7", "x"].publisher.decode(type: Int.self, decoder: Coder()).all(), "7 failed two")

  // Values that are left out do not use up what was asked for.
  expect(stream(1, 2, 3, 4).filter { $0 % 2 == 0 }.all(.max(1)), "2")
  expect(stream(1, 2, 3, 4).filter { $0 % 2 == 0 }.filter { $0 > 2 }.all(), "4 finished")
  expect(stream(1, 2, 3, 4).tryFilter { _ in throw Trouble.one }.all(), "failed one")
  expect(stream(1, 2, 3, 4).compactMap { $0 > 2 ? "\($0)" : nil }.all(.max(1)), "3")
  expect(stream(1, 2).tryCompactMap { _ -> Int? in nil }.all(), "finished")
  expect(stream(1, 1, 2, 1).removeDuplicates().all(), "1 2 1 finished")
  expect(stream(1, 3, 4).removeDuplicates { $0 % 2 == $1 % 2 }.all(), "1 4 finished")
  expect(stream(1, 3, 4).tryRemoveDuplicates { _, _ in throw Trouble.one }.all(), "1 failed one")
  expect(stream(1, 2, 3).scan(0, +).all(), "1 3 6 finished")
  expect(stream(1, 2, 3).tryScan(0) { if $1 == 2 { throw Trouble.one } else { return $0 + $1 } }.all(), "1 failed one")

  expect(stream(1, 2, 3).prefix(2).all(), "1 2 finished")
  expect(stream(1, 2, 3).prefix(0).all(), "finished")
  expect(stream(1, 2, 3, 4).output(in: 1...2).all(), "2 3 finished")
  expect(stream(1, 2, 3, 4).output(at: 3).all(), "4 finished")
  expect(stream(1, 2, 3, 4).dropFirst().all(.max(1)), "2")
  expect(stream(1, 2, 3, 1).drop { $0 < 3 }.all(), "3 1 finished")
  expect(stream(1, 2, 3).tryDrop { _ in throw Trouble.one }.all(), "failed one")
  expect(stream(1, 2, 3, 1).prefix { $0 < 3 }.all(), "1 2 finished")
  expect(stream(1, 2, 3, 1).tryPrefix { $0 < 3 }.all(), "1 2 finished")

  // One value, when it is wanted.
  expect(stream(1, 2, 3).reduce(0, +).all(), "6 finished")
  expect(stream(1, 2, 3).reduce(0, +).all(.none), "")
  expect(stream(1, 2, 3).tryReduce(0) { _, _ in throw Trouble.one }.all(), "failed one")
  expect(stream(1, 2, 3).collect().all(), "[1, 2, 3] finished")
  expect(stream().collect().all(), "[] finished")
  expect(failing(1).collect().all(), "failed one")
  expect(stream(1, 2, 3).count().all(), "3 finished")
  expect(stream(1, 2, 3).ignoreOutput().all(), "finished")
  expect(stream(1, 2, 3).first().all(), "1 finished")
  expect(stream().first().all(), "finished")
  expect(stream(1, 2, 3).first { $0 > 1 }.all(), "2 finished")
  expect(stream(1, 2, 3).tryFirst { _ in throw Trouble.one }.all(), "failed one")
  expect(stream(1, 2, 3).last().all(), "3 finished")
  expect(stream(1, 2, 3).last { $0 < 3 }.all(), "2 finished")
  expect(stream(1, 2, 3).tryLast { $0 < 2 }.all(), "1 finished")
  expect(stream(1, 3, 2).max().all(), "3 finished")
  expect(stream(2, 1, 3).min().all(), "1 finished")
  expect(stream(2, 1, 3).tryMin { _, _ in throw Trouble.one }.all(), "failed one")
  expect(stream(2, 1, 3).tryMax { $0 < $1 }.all(), "3 finished")
  expect(stream(2, 1, 3).contains(1).all(), "true finished")
  expect(stream(2, 1, 3).contains(7).all(), "false finished")
  expect(stream(2, 1, 3).contains { $0 > 2 }.all(), "true finished")
  expect(stream(2, 1, 3).allSatisfy { $0 > 1 }.all(), "false finished")
  expect(stream(2, 1, 3).allSatisfy { $0 > 0 }.all(), "true finished")
  expect(stream(2, 1, 3).tryAllSatisfy { _ in throw Trouble.one }.all(), "failed one")
  expect(stream(2, 1, 3).tryContains { _ in throw Trouble.one }.all(), "failed one")

  // Upstream hears what the documentation says.
  let source = Source<Int, Trouble>()
  let first = source.first().probe(.max(1))
  expect(source.log(), "unlimited")
  source.send(1)
  expect(source.log(), "cancel")
  expect(first.said(), "subscribed 1 finished")
  let groups = source.collect(3).probe(.max(2))
  expect(source.log(), "max(6)")
  for n in 1...4 { source.send(n) }
  expect(groups.said(), "subscribed [1, 2, 3]")
  source.end()
  expect(groups.said(), "[4] finished")
  expect(stream(1, 2, 3).collect(2).all(), "[1, 2] [3] finished")

  // A replacement waits until it is wanted.
  let replaced = failing(1).replaceError(with: 9).probe(.max(1))
  expect(replaced.said(), "subscribed 1")
  replaced.subscription?.request(.max(1))
  expect(replaced.said(), "9 finished")
  expect(stream().replaceEmpty(with: 4).all(), "4 finished")
  expect(stream(1).replaceEmpty(with: 4).all(), "1 finished")
  expect(failing().replaceEmpty(with: 4).all(), "failed one")
  expect(stream().replaceEmpty(with: 4).all(.none), "")
  expect(stream(1, 2).assertNoFailure().all(), "1 2 finished")

  expect(stream(1).first().upstream.description, "AnyPublisher")
  expect([1].publisher.eraseToAnyPublisher().eraseToAnyPublisher().all(), "1 finished")
  expect(Publishers.First(upstream: Just(1)) == Publishers.First(upstream: Just(1)), true)
  expect(Publishers.Output(upstream: Just(1), range: 0..<1) == Publishers.Output(upstream: Just(1), range: 0..<2), false)

  // Buffers
  let full = source.buffer(size: 2, prefetch: .keepFull, whenFull: .dropOldest).probe(.none)
  expect(source.log(), "max(2)")
  for n in 1...3 { source.send(n) }
  expect(full.said(), "subscribed")
  full.subscription?.request(.max(1))
  expect(full.said(), "2")
  expect(source.log(), "max(1)")
  source.end()
  full.subscription?.request(.unlimited)
  expect(full.said(), "3 finished")
  let newest = source.buffer(size: 2, prefetch: .byRequest, whenFull: .dropNewest).probe(.none)
  for n in 1...3 { source.send(n) }
  newest.subscription?.request(.unlimited)
  expect(newest.said(), "subscribed 1 2")
  expect(source.log(), "unlimited")
  source.send(4)
  expect(newest.said(), "4")
  let strict = source.buffer(size: 1, prefetch: .byRequest, whenFull: .customError { .two }).probe(.none)
  source.send(1)
  source.send(2)
  expect(source.log(), "cancel")
  strict.subscription?.request(.max(1))
  expect(strict.said(), "subscribed 1 failed two")
}

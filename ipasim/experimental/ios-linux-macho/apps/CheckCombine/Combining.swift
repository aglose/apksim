import Combine

private func stream(_ values: Int...) -> AnyPublisher<Int, Never> { AnyPublisher(values.publisher) }

func combining() {
  typealias Ints = PassthroughSubject<Int, Trouble>
  let a = Ints(), b = Ints(), c = Ints()

  // Merge
  let merged = a.merge(with: b).probe()
  a.send(1); b.send(2); a.send(3)
  a.send(completion: .finished)
  b.send(4)
  expect(merged.said(), "subscribed 1 2 3 4")
  b.send(completion: .finished)
  expect(merged.said(), "finished")
  expect(stream(1, 2).merge(with: stream(3), stream(4)).all(), "1 2 3 4 finished")
  expect(stream(1).merge(with: stream(2)).merge(with: stream(3), stream(4), stream(5)).all(), "1 2 3 4 5 finished")
  expect(Publishers.MergeMany(stream(1, 2), stream(3)).all(), "1 2 3 finished")
  expect(Publishers.MergeMany([AnyPublisher<Int, Never>]()).all(), "finished")
  let one = Publishers.Merge8(stream(1), stream(2), stream(3), stream(4), stream(5), stream(6), stream(7), stream(8))
  expect(one.all(), "1 2 3 4 5 6 7 8 finished")
  // With a limit it takes one of each and keeps it.
  let left = Source<Int, Trouble>(), right = Source<Int, Trouble>()
  let limited = left.merge(with: right).probe(.max(1))
  expect(left.log() + " " + right.log(), "max(1) max(1)")
  left.send(1)
  expect(left.log(), "max(1)")
  right.send(2)
  left.send(3)
  expect(limited.said(), "subscribed 1")
  limited.subscription?.request(.max(2))
  expect(limited.said(), "2 3")
  expect(left.log() + " " + right.log(), "max(1) max(1)")
  right.end(.failure(.two))
  expect(limited.said(), "failed two")
  expect(left.log(), "cancel")

  // CombineLatest, as in the documentation
  let d = Ints(), e = Ints()
  let latest = d.combineLatest(e).probe()
  d.send(1); d.send(2); e.send(2); d.send(3); d.send(45); e.send(22)
  expect(latest.said(), "subscribed (2, 2) (3, 2) (45, 2) (45, 22)")
  d.send(completion: .finished)
  e.send(1)
  expect(latest.said(), "(45, 1)")
  e.send(completion: .finished)
  expect(latest.said(), "finished")
  expect(stream(1, 2).combineLatest(stream(3, 4), stream(5)) { $0 + $1 + $2 }.all(), "11 finished")
  expect(stream(1).combineLatest(stream(3), stream(5), stream(6)).all(), "(1, 3, 5, 6) finished")
  let optional = CurrentValueSubject<Int?, Never>(nil)
  expect(optional.combineLatest(stream(1)).all(), "(nil, 1)")
  let few = c.combineLatest(CurrentValueSubject<Int, Trouble>(0)).probe(.max(1))
  c.send(1); c.send(2)
  expect(few.said(), "subscribed (1, 0)")
  few.subscription?.request(.max(1))
  c.send(3)
  expect(few.said(), "(3, 0)")
  // What the subscriber sends from inside is in the next tuple, and makes none itself, or this would not end.
  let state = CurrentValueSubject<Int, Never>(0), nudge = PassthroughSubject<Int, Never>()
  var told: [String] = []
  let nudging = state.combineLatest(nudge).sink { told.append("\($0)"); if told.count < 50 { nudge.send($0.1 + 1) } }
  nudge.send(1)
  expect(told.joined(separator: " "), "(0, 1)")
  state.send(5)
  expect(told.joined(separator: " "), "(0, 1) (5, 2)")
  nudging.cancel()
  // It is not lost: whichever publisher says something next, that tuple has the newest of all.
  let text = CurrentValueSubject<String, Never>("a"), limit = CurrentValueSubject<Int, Never>(3), ends = PassthroughSubject<Int, Never>()
  told = []
  let clamp = text.combineLatest(limit, ends) { "\($0) \($1) \($2)" }.sink { told.append($0); if text.value.count > 3 { text.send(String(text.value.prefix(3))); limit.send(4) } }
  ends.send(0); text.send("abcdef")
  expect(told, ["a 3 0", "abcdef 3 0"], "what was sent once from inside makes no tuple")
  ends.send(1)
  expect(told.last, "abc 4 1")
  text.send("wxyz")
  expect(told.last, "wxyz 4 1")
  limit.send(5)
  expect(told.last, "wxy 5 1", "the newest of the text, and of the limit")
  // Also when nothing comes any more: then it is told before the end.
  text.send("12345")
  for subject in [limit, CurrentValueSubject(0)] { subject.send(completion: .finished) }
  ends.send(completion: .finished)
  expect(told.last, "12345 5 1")
  text.send(completion: .finished)
  expect(told.last, "123 4 1")
  expect(told.count, 7)
  clamp.cancel()
  // What comes because the subscriber asks from inside is an answer.
  let asking = stream(1).combineLatest(stream(1, 2, 3)).probe(.none)
  asking.onValue = { _ in asking.subscription?.request(.max(1)) }
  asking.subscription?.request(.max(1))
  expect(asking.said(), "subscribed (1, 1) (1, 2) (1, 3) finished")
  expect(stream(1).combineLatest(stream(1, 2, 3)).probe(.max(1), more: .max(1)).said(), "subscribed (1, 1) (1, 2) (1, 3) finished")

  // Zip, as in the documentation
  let f = Ints(), g = PassthroughSubject<String, Trouble>()
  let zipped = f.zip(g).probe()
  f.send(1); f.send(2); g.send("A"); f.send(3); g.send("B")
  expect(zipped.said(), "subscribed (1, \"A\") (2, \"B\")")
  f.send(completion: .finished)
  expect(zipped.said(), "", "a value of it is left")
  g.send("C")
  expect(zipped.said(), "(3, \"C\") finished")
  expect(stream(1, 2, 3).zip(stream(4, 5)).all(), "(1, 4) (2, 5) finished")
  expect(stream(1, 2).zip(stream(3, 4), stream(5, 6)) { $0 + $1 + $2 }.all(.max(1)), "9")
  expect(stream(1).zip(stream(2), stream(3), stream(4)).all(), "(1, 2, 3, 4) finished")

  // FlatMap
  expect(stream(1, 2).flatMap { stream($0, $0 * 10) }.all(), "1 10 2 20 finished")
  expect(stream(1, 2).flatMap { stream($0, $0 * 10) }.all(.max(3)), "1 10 2")
  expect(stream(1, 2).setFailureType(to: Trouble.self).flatMap { stream($0) }.all(), "1 2 finished")
  expect(stream(1, 2).flatMap { Fail<Int, Trouble>(error: $0 == 1 ? .one : .two) }.all(), "failed one")
  let outer = Source<Int, Trouble>(), inner = [Ints(), Ints(), Ints()]
  let flat = outer.flatMap(maxPublishers: .max(2)) { inner[$0] }.probe()
  expect(outer.log(), "max(2)")
  outer.send(0); outer.send(1)
  inner[0].send(1); inner[1].send(2)
  inner[0].send(completion: .finished)
  expect(outer.log(), "max(1)")
  outer.send(2)
  outer.end()
  inner[2].send(3)
  inner[1].send(completion: .finished)
  expect(flat.said(), "subscribed 1 2 3")
  inner[2].send(completion: .finished)
  expect(flat.said(), "finished")

  // SwitchToLatest
  let outside = PassthroughSubject<PassthroughSubject<Int, Never>, Never>(), x = PassthroughSubject<Int, Never>(), y = PassthroughSubject<Int, Never>()
  let switched = outside.switchToLatest().probe()
  outside.send(x)
  x.send(1)
  outside.send(y)
  x.send(2); y.send(3)
  outside.send(completion: .finished)
  y.send(4)
  expect(switched.said(), "subscribed 1 3 4")
  y.send(completion: .finished)
  expect(switched.said(), "finished")
  expect(stream(1, 2).map { stream($0, $0) }.switchToLatest().all(), "1 1 2 2 finished")

  // One after the other
  expect(stream(1, 2).append(stream(3)).all(), "1 2 3 finished")
  expect(stream(1, 2).append(stream(3, 4)).all(.max(3)), "1 2 3")
  expect(stream(2).prepend(0, 1).append([3]).all(), "0 1 2 3 finished")
  expect(stream(2).setFailureType(to: Trouble.self).append(Fail(error: .one)).append(3).all(), "2 failed one")
  let start = Record<Int, Trouble>(output: [1, 2], completion: .failure(.one))
  expect(start.catch { _ in stream(8, 9) }.all(), "1 2 8 9 finished")
  expect(start.catch { _ in stream(8, 9) }.all(.max(3)), "1 2 8")
  expect(start.tryCatch { _ -> AnyPublisher<Int, Never> in throw Trouble.two }.all(), "1 2 failed two")
  expect(start.tryCatch { _ in stream(8) }.all(), "1 2 8 finished")
  var tries = 0
  let flaky = Deferred { () -> AnyPublisher<Int, Trouble> in
    tries += 1
    return tries < 4 ? Fail(error: .one).eraseToAnyPublisher() : Just(tries).setFailureType(to: Trouble.self).eraseToAnyPublisher()
  }
  expect(flaky.retry(2).all(), "failed one")
  expect(tries, 3)
  expect(flaky.retry(2).all(), "4 finished")
  expect(start.retry(1).all(.max(3)), "1 2 1")
  tries = -100_000
  expect(flaky.retry(200_000).all(), "4 finished", "no deeper for each try")

  // Until another has a value
  let up = Ints(), gate = Ints()
  let dropping = up.drop(untilOutputFrom: gate).probe()
  up.send(1); gate.send(0); up.send(2); gate.send(0); up.send(3)
  expect(dropping.said(), "subscribed 2 3")
  let taking = up.prefix(untilOutputFrom: gate).probe()
  up.send(1); gate.send(0); up.send(2)
  expect(taking.said(), "subscribed 1 finished")
  expect(up.prefix(untilOutputFrom: Just(0)).all(), "finished")
  up.send(completion: .finished)
  expect(dropping.said(), "1 2 finished")

  // Who cancels cancels all.
  let l = Source<Int, Never>(), r = Source<Int, Never>()
  let both = l.combineLatest(r).probe()
  both.subscription?.cancel()
  expect(l.log() + ", " + r.log(), "unlimited cancel, unlimited cancel")

  expect(Publishers.Merge(Just(1), Just(2)) == Publishers.Merge(Just(1), Just(2)), true)
  expect(Publishers.Zip(Just(1), Just(2)) == Publishers.Zip(Just(1), Just(3)), false)
}

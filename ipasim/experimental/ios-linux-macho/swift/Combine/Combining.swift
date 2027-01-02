// Operators with more than one publisher above them: merge, combineLatest, zip, flatMap, switchToLatest, append, catch, retry.

/// A hub with several publishers above it.
private class Junction<Downstream: Subscriber>: Hub<Downstream> {
  final var sources = Sources()

  /// What a publisher is asked for when it comes. With the lock held: a request of the subscriber is either in this or goes to it later.
  func due(_ index: Int) -> Subscribers.Demand { demand }

  /// Subscribes under a number of `sources`.
  final func attach<P: Publisher>(
    _ index: Int, _ publisher: P, value: @escaping (P.Output) -> Void, completion: @escaping (Subscribers.Completion<P.Failure>) -> Void
  ) {
    lock()
    let isWanted = isOpen && !sources.isDone(index)
    unlock()
    guard isWanted else { return }
    publisher.subscribe(
      Leg<P.Output, P.Failure>(
        name,
        subscription: {
          self.lock()
          let isFirst = self.sources.start(index, $0)
          let due = self.due(index)
          self.unlock()
          if !isFirst { $0.cancel() } else if due > 0 { $0.request(due) }
        },
        value: {
          value($0)
          return .none
        }, completion: completion))
  }
  override func ended() {
    let left = sources.stopAll()
    unlock()
    for subscription in left { subscription.cancel() }
  }
}

// MARK: - Merging

/// Values from any number of publishers, one after the other. Without a limit it asks each for everything; else for one value, which waits
/// here until it is wanted, and then for the next.
private class Merging<Downstream: Subscriber>: Junction<Downstream> {
  private var waiting = Queue<(Int, Downstream.Input)>()

  final func merge<P: Publisher>(_ index: Int, _ publisher: P) where P.Output == Downstream.Input, P.Failure == Downstream.Failure {
    attach(
      index, publisher,
      value: { value in
        self.lock()
        guard !self.sources.isDone(index) else { return self.unlock() }
        guard self.demand > 0 else {
          self.waiting.append((index, value))
          return self.unlock()
        }
        self.push(value)
        // Without a limit it has been asked for everything already, or is just being asked.
        let next = self.demand == .unlimited ? nil : self.sources[index]
        self.flush()
        next?.request(.max(1))
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(index) else { return self.unlock() }
        _ = self.sources.stop(index)
        if case .failure = completion { self.push(completion: completion) } else { self.checkEnd() }
        self.flush()
        self.sourceEnded(index)
      })
  }
  func sourceEnded(_ index: Int) {}
  override func due(_ index: Int) -> Subscribers.Demand { demand == .unlimited ? .unlimited : .max(1) }

  /// With the lock held.
  final func checkEnd() { if sources.active == 0, waiting.isEmpty { push(completion: .finished) } }
  func isInner(_ index: Int) -> Bool { true }

  override func asked(_ demand: Subscribers.Demand) {
    var refill: [Subscription] = []
    while self.demand > 0, let (index, value) = waiting.popFirst() {
      push(value)
      if self.demand != .unlimited, let source = sources[index] { refill.append(source) }
    }
    checkEnd()
    // The first time that there is no limit. Asking again does no harm.
    if demand == .unlimited { refill = sources.inner(isInner) }
    flush()
    for source in refill { source.request(demand == .unlimited ? .unlimited : .max(1)) }
  }
}
extension Sources {
  fileprivate func inner(_ isIncluded: (Int) -> Bool) -> [Subscription] { entries.filter { isIncluded($0.0) }.map(\.1) }
}

private func merge<S: Subscriber>(_ subscriber: S, _ count: Int, _ attach: (Merging<S>) -> Void) {
  let merging = Merging(subscriber, "Merge")
  merging.sources = Sources(count)
  if count == 0 { merging.push(completion: .finished) }
  merging.start()
  attach(merging)
}

extension Publishers {
  public struct Merge<A, B>: Publisher where A: Publisher, B: Publisher, A.Failure == B.Failure, A.Output == B.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
    public func receive<S>(subscriber: S) where S: Subscriber, B.Failure == S.Failure, B.Output == S.Input {
      Combine.merge(subscriber, 2) { $0.merge(0, a); $0.merge(1, b) }
    }
  }
  public struct Merge3<A, B, C>: Publisher
  where A: Publisher, B: Publisher, C: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
    public func receive<S>(subscriber: S) where S: Subscriber, C.Failure == S.Failure, C.Output == S.Input {
      Combine.merge(subscriber, 3) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c) }
    }
  }
  public struct Merge4<A, B, C, D>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
    public func receive<S>(subscriber: S) where S: Subscriber, D.Failure == S.Failure, D.Output == S.Input {
      Combine.merge(subscriber, 4) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c); $0.merge(3, d) }
    }
  }
  public struct Merge5<A, B, C, D, E>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E
    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E) { (self.a, self.b, self.c, self.d, self.e) = (a, b, c, d, e) }
    public func receive<S>(subscriber: S) where S: Subscriber, E.Failure == S.Failure, E.Output == S.Input {
      Combine.merge(subscriber, 5) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c); $0.merge(3, d); $0.merge(4, e) }
    }
  }
  public struct Merge6<A, B, C, D, E, F>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E
    public let f: F
    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F) { (self.a, self.b, self.c, self.d, self.e, self.f) = (a, b, c, d, e, f) }
    public func receive<S>(subscriber: S) where S: Subscriber, F.Failure == S.Failure, F.Output == S.Input {
      Combine.merge(subscriber, 6) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c); $0.merge(3, d); $0.merge(4, e); $0.merge(5, f) }
    }
  }
  public struct Merge7<A, B, C, D, E, F, G>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E
    public let f: F
    public let g: G
    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G) { (self.a, self.b, self.c, self.d, self.e, self.f, self.g) = (a, b, c, d, e, f, g) }
    public func receive<S>(subscriber: S) where S: Subscriber, G.Failure == S.Failure, G.Output == S.Input {
      Combine.merge(subscriber, 7) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c); $0.merge(3, d); $0.merge(4, e); $0.merge(5, f); $0.merge(6, g) }
    }
  }
  public struct Merge8<A, B, C, D, E, F, G, H>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher, H: Publisher,
  A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output, G.Failure == H.Failure, G.Output == H.Output {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E
    public let f: F
    public let g: G
    public let h: H
    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H) { (self.a, self.b, self.c, self.d, self.e, self.f, self.g, self.h) = (a, b, c, d, e, f, g, h) }
    public func receive<S>(subscriber: S) where S: Subscriber, H.Failure == S.Failure, H.Output == S.Input {
      Combine.merge(subscriber, 8) { $0.merge(0, a); $0.merge(1, b); $0.merge(2, c); $0.merge(3, d); $0.merge(4, e); $0.merge(5, f); $0.merge(6, g); $0.merge(7, h) }
    }
  }
  public struct MergeMany<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let publishers: [Upstream]
    public init(_ upstream: Upstream...) { publishers = upstream }
    public init<S>(_ upstream: S) where Upstream == S.Element, S: Swift.Sequence { publishers = Array(upstream) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      Combine.merge(subscriber, publishers.count) { for (index, publisher) in publishers.enumerated() { $0.merge(index, publisher) } }
    }
    public func merge(with other: Upstream) -> Publishers.MergeMany<Upstream> { .init(publishers + [other]) }
  }
}
extension Publishers.Merge: Equatable where A: Equatable, B: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b }
}
extension Publishers.Merge3: Equatable where A: Equatable, B: Equatable, C: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c }
}
extension Publishers.Merge4: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d }
}
extension Publishers.Merge5: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable, E: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d && lhs.e == rhs.e }
}
extension Publishers.Merge6: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable, E: Equatable, F: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d && lhs.e == rhs.e && lhs.f == rhs.f }
}
extension Publishers.Merge7: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable, E: Equatable, F: Equatable, G: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d && lhs.e == rhs.e && lhs.f == rhs.f && lhs.g == rhs.g }
}
extension Publishers.Merge8: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable, E: Equatable, F: Equatable, G: Equatable, H: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d && lhs.e == rhs.e && lhs.f == rhs.f && lhs.g == rhs.g && lhs.h == rhs.h }
}
extension Publishers.Merge {
  public func merge<P>(with other: P) -> Publishers.Merge3<A, B, P>
  where P: Publisher, B.Failure == P.Failure, B.Output == P.Output {
    .init(a, b, other)
  }
  public func merge<Z, Y>(with z: Z, _ y: Y) -> Publishers.Merge4<A, B, Z, Y>
  where Z: Publisher, Y: Publisher, B.Failure == Z.Failure, B.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output {
    .init(a, b, z, y)
  }
  public func merge<Z, Y, X>(with z: Z, _ y: Y, _ x: X) -> Publishers.Merge5<A, B, Z, Y, X>
  where Z: Publisher, Y: Publisher, X: Publisher, B.Failure == Z.Failure, B.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output {
    .init(a, b, z, y, x)
  }
  public func merge<Z, Y, X, W>(with z: Z, _ y: Y, _ x: X, _ w: W) -> Publishers.Merge6<A, B, Z, Y, X, W>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, B.Failure == Z.Failure, B.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output {
    .init(a, b, z, y, x, w)
  }
  public func merge<Z, Y, X, W, V>(with z: Z, _ y: Y, _ x: X, _ w: W, _ v: V) -> Publishers.Merge7<A, B, Z, Y, X, W, V>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, V: Publisher, B.Failure == Z.Failure, B.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output, W.Failure == V.Failure, W.Output == V.Output {
    .init(a, b, z, y, x, w, v)
  }
  public func merge<Z, Y, X, W, V, U>(with z: Z, _ y: Y, _ x: X, _ w: W, _ v: V, _ u: U) -> Publishers.Merge8<A, B, Z, Y, X, W, V, U>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, V: Publisher, U: Publisher, B.Failure == Z.Failure, B.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output, W.Failure == V.Failure, W.Output == V.Output, V.Failure == U.Failure, V.Output == U.Output {
    .init(a, b, z, y, x, w, v, u)
  }
}
extension Publishers.Merge3 {
  public func merge<P>(with other: P) -> Publishers.Merge4<A, B, C, P>
  where P: Publisher, C.Failure == P.Failure, C.Output == P.Output {
    .init(a, b, c, other)
  }
  public func merge<Z, Y>(with z: Z, _ y: Y) -> Publishers.Merge5<A, B, C, Z, Y>
  where Z: Publisher, Y: Publisher, C.Failure == Z.Failure, C.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output {
    .init(a, b, c, z, y)
  }
  public func merge<Z, Y, X>(with z: Z, _ y: Y, _ x: X) -> Publishers.Merge6<A, B, C, Z, Y, X>
  where Z: Publisher, Y: Publisher, X: Publisher, C.Failure == Z.Failure, C.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output {
    .init(a, b, c, z, y, x)
  }
  public func merge<Z, Y, X, W>(with z: Z, _ y: Y, _ x: X, _ w: W) -> Publishers.Merge7<A, B, C, Z, Y, X, W>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, C.Failure == Z.Failure, C.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output {
    .init(a, b, c, z, y, x, w)
  }
  public func merge<Z, Y, X, W, V>(with z: Z, _ y: Y, _ x: X, _ w: W, _ v: V) -> Publishers.Merge8<A, B, C, Z, Y, X, W, V>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, V: Publisher, C.Failure == Z.Failure, C.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output, W.Failure == V.Failure, W.Output == V.Output {
    .init(a, b, c, z, y, x, w, v)
  }
}
extension Publishers.Merge4 {
  public func merge<P>(with other: P) -> Publishers.Merge5<A, B, C, D, P>
  where P: Publisher, D.Failure == P.Failure, D.Output == P.Output {
    .init(a, b, c, d, other)
  }
  public func merge<Z, Y>(with z: Z, _ y: Y) -> Publishers.Merge6<A, B, C, D, Z, Y>
  where Z: Publisher, Y: Publisher, D.Failure == Z.Failure, D.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output {
    .init(a, b, c, d, z, y)
  }
  public func merge<Z, Y, X>(with z: Z, _ y: Y, _ x: X) -> Publishers.Merge7<A, B, C, D, Z, Y, X>
  where Z: Publisher, Y: Publisher, X: Publisher, D.Failure == Z.Failure, D.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output {
    .init(a, b, c, d, z, y, x)
  }
  public func merge<Z, Y, X, W>(with z: Z, _ y: Y, _ x: X, _ w: W) -> Publishers.Merge8<A, B, C, D, Z, Y, X, W>
  where Z: Publisher, Y: Publisher, X: Publisher, W: Publisher, D.Failure == Z.Failure, D.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output, X.Failure == W.Failure, X.Output == W.Output {
    .init(a, b, c, d, z, y, x, w)
  }
}
extension Publishers.Merge5 {
  public func merge<P>(with other: P) -> Publishers.Merge6<A, B, C, D, E, P>
  where P: Publisher, E.Failure == P.Failure, E.Output == P.Output {
    .init(a, b, c, d, e, other)
  }
  public func merge<Z, Y>(with z: Z, _ y: Y) -> Publishers.Merge7<A, B, C, D, E, Z, Y>
  where Z: Publisher, Y: Publisher, E.Failure == Z.Failure, E.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output {
    .init(a, b, c, d, e, z, y)
  }
  public func merge<Z, Y, X>(with z: Z, _ y: Y, _ x: X) -> Publishers.Merge8<A, B, C, D, E, Z, Y, X>
  where Z: Publisher, Y: Publisher, X: Publisher, E.Failure == Z.Failure, E.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output, Y.Failure == X.Failure, Y.Output == X.Output {
    .init(a, b, c, d, e, z, y, x)
  }
}
extension Publishers.Merge6 {
  public func merge<P>(with other: P) -> Publishers.Merge7<A, B, C, D, E, F, P>
  where P: Publisher, F.Failure == P.Failure, F.Output == P.Output {
    .init(a, b, c, d, e, f, other)
  }
  public func merge<Z, Y>(with z: Z, _ y: Y) -> Publishers.Merge8<A, B, C, D, E, F, Z, Y>
  where Z: Publisher, Y: Publisher, F.Failure == Z.Failure, F.Output == Z.Output, Z.Failure == Y.Failure, Z.Output == Y.Output {
    .init(a, b, c, d, e, f, z, y)
  }
}
extension Publishers.Merge7 {
  public func merge<P>(with other: P) -> Publishers.Merge8<A, B, C, D, E, F, G, P>
  where P: Publisher, G.Failure == P.Failure, G.Output == P.Output {
    .init(a, b, c, d, e, f, g, other)
  }
}
extension Publisher {
  public func merge<P>(with other: P) -> Publishers.Merge<Self, P>
  where P: Publisher, Failure == P.Failure, Output == P.Output {
    .init(self, other)
  }
  public func merge<B, C>(with b: B, _ c: C) -> Publishers.Merge3<Self, B, C>
  where B: Publisher, C: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output {
    .init(self, b, c)
  }
  public func merge<B, C, D>(with b: B, _ c: C, _ d: D) -> Publishers.Merge4<Self, B, C, D>
  where B: Publisher, C: Publisher, D: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output {
    .init(self, b, c, d)
  }
  public func merge<B, C, D, E>(with b: B, _ c: C, _ d: D, _ e: E) -> Publishers.Merge5<Self, B, C, D, E>
  where B: Publisher, C: Publisher, D: Publisher, E: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output {
    .init(self, b, c, d, e)
  }
  public func merge<B, C, D, E, F>(with b: B, _ c: C, _ d: D, _ e: E, _ f: F) -> Publishers.Merge6<Self, B, C, D, E, F>
  where B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output {
    .init(self, b, c, d, e, f)
  }
  public func merge<B, C, D, E, F, G>(with b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G) -> Publishers.Merge7<Self, B, C, D, E, F, G>
  where B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output {
    .init(self, b, c, d, e, f, g)
  }
  public func merge<B, C, D, E, F, G, H>(with b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H) -> Publishers.Merge8<Self, B, C, D, E, F, G, H>
  where B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher, H: Publisher, Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output, G.Failure == H.Failure, G.Output == H.Output {
    .init(self, b, c, d, e, f, g, h)
  }
}
extension Publishers.MergeMany: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.publishers == rhs.publishers }
}
extension Publisher {
  public func merge(with other: Self) -> Publishers.MergeMany<Self> { .init([self, other]) }
}

extension Publishers {
  public struct FlatMap<NewPublisher, Upstream>: Publisher
  where NewPublisher: Publisher, Upstream: Publisher, NewPublisher.Failure == Upstream.Failure {
    public typealias Output = NewPublisher.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let maxPublishers: Subscribers.Demand
    public let transform: (Upstream.Output) -> NewPublisher
    public init(upstream: Upstream, maxPublishers: Subscribers.Demand, transform: @escaping (Upstream.Output) -> NewPublisher) {
      (self.upstream, self.maxPublishers, self.transform) = (upstream, maxPublishers, transform)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, NewPublisher.Output == S.Input, Upstream.Failure == S.Failure {
      FlatMapping(subscriber, maxPublishers).run(upstream, transform)
    }
  }
}
private final class FlatMapping<Downstream: Subscriber>: Merging<Downstream> {
  private let limit: Subscribers.Demand
  init(_ downstream: Downstream, _ limit: Subscribers.Demand) {
    self.limit = limit
    super.init(downstream, "FlatMap")
    sources = Sources(1)  // 0 is the publisher of the publishers
  }
  override func isInner(_ index: Int) -> Bool { index != 0 }
  override func due(_ index: Int) -> Subscribers.Demand { index == 0 ? limit : super.due(index) }

  func run<P: Publisher, New: Publisher>(_ upstream: P, _ transform: @escaping (P.Output) -> New)
  where New.Output == Downstream.Input, New.Failure == Downstream.Failure, P.Failure == Downstream.Failure {
    start()
    attach(
      0, upstream,
      value: { value in
        self.lock()
        let isActive = self.isOpen && !self.sources.isDone(0)
        self.unlock()
        guard isActive else { return }
        let publisher = transform(value)
        self.lock()
        guard self.isOpen else { return self.unlock() }
        let index = self.sources.add()
        self.unlock()
        self.merge(index, publisher)
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(0) else { return self.unlock() }
        _ = self.sources.stop(0)
        if case .failure = completion { self.push(completion: completion) } else { self.checkEnd() }
        self.flush()
      })
  }
  override func sourceEnded(_ index: Int) {
    guard limit != .unlimited else { return }
    lock()
    let upstream = sources[0]
    unlock()
    upstream?.request(.max(1))
  }
}
extension Publisher {
  public func flatMap<T, P>(maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P) -> Publishers.FlatMap<P, Self>
  where T == P.Output, P: Publisher, Failure == P.Failure {
    .init(upstream: self, maxPublishers: maxPublishers, transform: transform)
  }
  public func flatMap<P>(maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P)
    -> Publishers.FlatMap<Publishers.SetFailureType<P, Failure>, Self> where P: Publisher, P.Failure == Never {
    .init(upstream: self, maxPublishers: maxPublishers) { transform($0).setFailureType(to: Failure.self) }
  }
}
extension Publisher where Failure == Never {
  public func flatMap<P>(maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P)
    -> Publishers.FlatMap<P, Publishers.SetFailureType<Self, P.Failure>> where P: Publisher {
    .init(upstream: setFailureType(to: P.Failure.self), maxPublishers: maxPublishers, transform: transform)
  }
  public func flatMap<P>(maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P) -> Publishers.FlatMap<P, Self>
  where P: Publisher, P.Failure == Never {
    .init(upstream: self, maxPublishers: maxPublishers, transform: transform)
  }
}

// MARK: - Switching

extension Publishers {
  public struct SwitchToLatest<P, Upstream>: Publisher where P: Publisher, P == Upstream.Output, Upstream: Publisher, P.Failure == Upstream.Failure {
    public typealias Output = P.Output
    public typealias Failure = P.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, P.Output == S.Input, Upstream.Failure == S.Failure {
      Switching(subscriber, "SwitchToLatest").run(upstream)
    }
  }
}
/// The demand that is left goes to each new publisher.
private final class Switching<Downstream: Subscriber>: Junction<Downstream> {
  private var latest: Int?
  override func due(_ index: Int) -> Subscribers.Demand { index == 0 ? .unlimited : demand }

  func run<P: Publisher>(_ upstream: P)
  where P.Output: Publisher, P.Output.Output == Downstream.Input, P.Output.Failure == Downstream.Failure, P.Failure == Downstream.Failure {
    sources = Sources(1)
    start()
    attach(
      0, upstream,
      value: { publisher in
        self.lock()
        guard self.isOpen, !self.sources.isDone(0) else { return self.unlock() }
        let old = self.latest.flatMap { self.sources.stop($0) }
        let index = self.sources.add()
        self.latest = index
        self.unlock()
        old?.cancel()
        self.follow(index, publisher)
      },
      completion: { self.end(0, $0) })
  }
  private func end(_ index: Int, _ completion: Subscribers.Completion<Downstream.Failure>) {
    lock()
    guard !sources.isDone(index) else { return unlock() }
    _ = sources.stop(index)
    if case .failure = completion { push(completion: completion) } else if sources.active == 0 { push(completion: .finished) }
    flush()
  }
  private func follow<P: Publisher>(_ index: Int, _ publisher: P) where P.Output == Downstream.Input, P.Failure == Downstream.Failure {
    attach(
      index, publisher,
      value: { value in
        self.lock()
        if !self.sources.isDone(index) { self.push(value) }
        self.flush()
      },
      completion: { self.end(index, $0) })
  }
  override func asked(_ demand: Subscribers.Demand) {
    let source = latest.flatMap { sources[$0] }
    unlock()
    source?.request(demand)
  }
}
extension Publisher where Output: Publisher, Output.Failure == Failure {
  public func switchToLatest() -> Publishers.SwitchToLatest<Output, Self> { .init(upstream: self) }
}
extension Publisher where Failure == Never, Output: Publisher {
  public func switchToLatest() -> Publishers.SwitchToLatest<Output, Publishers.SetFailureType<Self, Output.Failure>> {
    .init(upstream: setFailureType(to: Output.Failure.self))
  }
}
extension Publisher where Failure == Never, Output: Publisher, Output.Failure == Never {
  public func switchToLatest() -> Publishers.SwitchToLatest<Output, Self> { .init(upstream: self) }
}
extension Publisher where Output: Publisher, Output.Failure == Never {
  public func switchToLatest()
    -> Publishers.SwitchToLatest<Publishers.SetFailureType<Output, Failure>, Publishers.Map<Self, Publishers.SetFailureType<Output, Failure>>> {
    .init(upstream: map { $0.setFailureType(to: Failure.self) })
  }
}

// MARK: - Tuples

/// Has a place for each publisher and makes a tuple of them.
private class Joining<Downstream: Subscriber>: Junction<Downstream> {
  private var asked = Subscribers.Demand.none
  /// Publishers are being asked for more: what they say meanwhile answers that.
  final var requests = 0
  final override func due(_ index: Int) -> Subscribers.Demand { asked }

  final func join<P: Publisher>(_ index: Int, _ publisher: P) where P.Failure == Downstream.Failure {
    attach(
      index, publisher,
      value: { value in
        self.lock()
        if self.isOpen, !self.sources.isDone(index) { self.take(index, value) }
        self.flush()
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(index) else { return self.unlock() }
        _ = self.sources.stop(index)
        if case .failure = completion { self.push(completion: completion) } else { self.finished(index) }
        self.flush()
      })
  }
  /// Both with the lock held.
  func take(_ index: Int, _ value: Any) { abstract() }
  func finished(_ index: Int) { abstract() }

  final override func asked(_ demand: Subscribers.Demand) {
    asked += demand
    requests += 1
    let all = sources.subscriptions
    unlock()
    for subscription in all { subscription.request(demand) }
    lock()
    requests -= 1
    unlock()
  }
}
private final class LatestJoining<Downstream: Subscriber>: Joining<Downstream> {
  private var values: [Any?]
  private var missing: Int
  /// Something is in `values` that the subscriber sent from inside, and that no tuple had yet.
  private var isBehind = false
  private let make: ([Any?]) -> Downstream.Input
  init(_ downstream: Downstream, _ count: Int, _ make: @escaping ([Any?]) -> Downstream.Input) {
    (values, missing, self.make) = (Array(repeating: nil, count: count), count, make)
    super.init(downstream, "CombineLatest")
    sources = Sources(count)
  }
  override func take(_ index: Int, _ value: Any) {
    if values[index] == nil { missing -= 1 }
    values[index] = .some(value)
    // What the subscriber sends while it is told a tuple is in the next one and makes none itself: Apple's loses a last value that comes
    // while the subscriber is busy (forums.swift.org/t/39226), and apps send to one of the publishers from the sink, which would not end.
    // UNDOCUMENTED. Here only for the same thread: a value of another one is told when the subscriber is done.
    if isInside, requests == 0 {
      isBehind = true
      return
    }
    tell()
  }
  private func tell() {
    guard missing == 0, demand > 0 else { return }
    isBehind = false
    push(make(values))
  }
  override func finished(_ index: Int) {
    guard sources.active == 0 else { return }
    if isBehind { tell() }  // there is no next one
    push(completion: .finished)
  }
}
private final class ZipJoining<Downstream: Subscriber>: Joining<Downstream> {
  private var values: [Queue<Any>]
  private let make: ([Any?]) -> Downstream.Input
  init(_ downstream: Downstream, _ count: Int, _ make: @escaping ([Any?]) -> Downstream.Input) {
    (values, self.make) = (Array(repeating: Queue(), count: count), make)
    super.init(downstream, "Zip")
    sources = Sources(count)
  }
  override func take(_ index: Int, _ value: Any) {
    values[index].append(value)
    guard values.allSatisfy({ !$0.isEmpty }) else { return }
    push(make(values.indices.map { values[$0].popFirst() }))
    checkEnd()
  }
  override func finished(_ index: Int) { checkEnd() }
  /// One that has ended and of which nothing is left: there is no more to come.
  private func checkEnd() { if values.indices.contains(where: { sources.isDone($0) && values[$0].isEmpty }) { push(completion: .finished) } }
}
extension Publishers {
  public struct CombineLatest<A, B>: Publisher
  where A: Publisher, B: Publisher, A.Failure == B.Failure {
    public typealias Output = (A.Output, B.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
    public func receive<S>(subscriber: S) where S: Subscriber, B.Failure == S.Failure, S.Input == (A.Output, B.Output) {
      let joining = LatestJoining(subscriber, 2) { ($0[0]! as! A.Output, $0[1]! as! B.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
    }
  }
  public struct CombineLatest3<A, B, C>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, A.Failure == B.Failure, B.Failure == C.Failure {
    public typealias Output = (A.Output, B.Output, C.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
    public func receive<S>(subscriber: S) where S: Subscriber, C.Failure == S.Failure, S.Input == (A.Output, B.Output, C.Output) {
      let joining = LatestJoining(subscriber, 3) { ($0[0]! as! A.Output, $0[1]! as! B.Output, $0[2]! as! C.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
      joining.join(2, c)
    }
  }
  public struct CombineLatest4<A, B, C, D>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
    public typealias Output = (A.Output, B.Output, C.Output, D.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
    public func receive<S>(subscriber: S) where S: Subscriber, D.Failure == S.Failure, S.Input == (A.Output, B.Output, C.Output, D.Output) {
      let joining = LatestJoining(subscriber, 4) { ($0[0]! as! A.Output, $0[1]! as! B.Output, $0[2]! as! C.Output, $0[3]! as! D.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
      joining.join(2, c)
      joining.join(3, d)
    }
  }
}
extension Publishers.CombineLatest: Equatable where A: Equatable, B: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b }
}
extension Publishers.CombineLatest3: Equatable where A: Equatable, B: Equatable, C: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c }
}
extension Publishers.CombineLatest4: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d }
}
extension Publisher {
  public func combineLatest<P>(_ other: P) -> Publishers.CombineLatest<Self, P>
  where P: Publisher, Failure == P.Failure {
    .init(self, other)
  }
  public func combineLatest<P, T>(
    _ other: P, _ transform: @escaping (Output, P.Output) -> T
  ) -> Publishers.Map<Publishers.CombineLatest<Self, P>, T> where P: Publisher, Failure == P.Failure {
    combineLatest(other).map { transform($0.0, $0.1) }
  }
  public func combineLatest<P, Q>(_ publisher1: P, _ publisher2: Q) -> Publishers.CombineLatest3<Self, P, Q>
  where P: Publisher, Q: Publisher, Failure == P.Failure, P.Failure == Q.Failure {
    .init(self, publisher1, publisher2)
  }
  public func combineLatest<P, Q, T>(
    _ publisher1: P, _ publisher2: Q, _ transform: @escaping (Output, P.Output, Q.Output) -> T
  ) -> Publishers.Map<Publishers.CombineLatest3<Self, P, Q>, T> where P: Publisher, Q: Publisher, Failure == P.Failure, P.Failure == Q.Failure {
    combineLatest(publisher1, publisher2).map { transform($0.0, $0.1, $0.2) }
  }
  public func combineLatest<P, Q, R>(_ publisher1: P, _ publisher2: Q, _ publisher3: R) -> Publishers.CombineLatest4<Self, P, Q, R>
  where P: Publisher, Q: Publisher, R: Publisher, Failure == P.Failure, P.Failure == Q.Failure, Q.Failure == R.Failure {
    .init(self, publisher1, publisher2, publisher3)
  }
  public func combineLatest<P, Q, R, T>(
    _ publisher1: P, _ publisher2: Q, _ publisher3: R, _ transform: @escaping (Output, P.Output, Q.Output, R.Output) -> T
  ) -> Publishers.Map<Publishers.CombineLatest4<Self, P, Q, R>, T> where P: Publisher, Q: Publisher, R: Publisher, Failure == P.Failure, P.Failure == Q.Failure, Q.Failure == R.Failure {
    combineLatest(publisher1, publisher2, publisher3).map { transform($0.0, $0.1, $0.2, $0.3) }
  }
}
extension Publishers {
  public struct Zip<A, B>: Publisher
  where A: Publisher, B: Publisher, A.Failure == B.Failure {
    public typealias Output = (A.Output, B.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
    public func receive<S>(subscriber: S) where S: Subscriber, B.Failure == S.Failure, S.Input == (A.Output, B.Output) {
      let joining = ZipJoining(subscriber, 2) { ($0[0]! as! A.Output, $0[1]! as! B.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
    }
  }
  public struct Zip3<A, B, C>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, A.Failure == B.Failure, B.Failure == C.Failure {
    public typealias Output = (A.Output, B.Output, C.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
    public func receive<S>(subscriber: S) where S: Subscriber, C.Failure == S.Failure, S.Input == (A.Output, B.Output, C.Output) {
      let joining = ZipJoining(subscriber, 3) { ($0[0]! as! A.Output, $0[1]! as! B.Output, $0[2]! as! C.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
      joining.join(2, c)
    }
  }
  public struct Zip4<A, B, C, D>: Publisher
  where A: Publisher, B: Publisher, C: Publisher, D: Publisher, A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
    public typealias Output = (A.Output, B.Output, C.Output, D.Output)
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
    public func receive<S>(subscriber: S) where S: Subscriber, D.Failure == S.Failure, S.Input == (A.Output, B.Output, C.Output, D.Output) {
      let joining = ZipJoining(subscriber, 4) { ($0[0]! as! A.Output, $0[1]! as! B.Output, $0[2]! as! C.Output, $0[3]! as! D.Output) }
      joining.start()
      joining.join(0, a)
      joining.join(1, b)
      joining.join(2, c)
      joining.join(3, d)
    }
  }
}
extension Publishers.Zip: Equatable where A: Equatable, B: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b }
}
extension Publishers.Zip3: Equatable where A: Equatable, B: Equatable, C: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c }
}
extension Publishers.Zip4: Equatable where A: Equatable, B: Equatable, C: Equatable, D: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b && lhs.c == rhs.c && lhs.d == rhs.d }
}
extension Publisher {
  public func zip<P>(_ other: P) -> Publishers.Zip<Self, P>
  where P: Publisher, Failure == P.Failure {
    .init(self, other)
  }
  public func zip<P, T>(
    _ other: P, _ transform: @escaping (Output, P.Output) -> T
  ) -> Publishers.Map<Publishers.Zip<Self, P>, T> where P: Publisher, Failure == P.Failure {
    zip(other).map { transform($0.0, $0.1) }
  }
  public func zip<P, Q>(_ publisher1: P, _ publisher2: Q) -> Publishers.Zip3<Self, P, Q>
  where P: Publisher, Q: Publisher, Failure == P.Failure, P.Failure == Q.Failure {
    .init(self, publisher1, publisher2)
  }
  public func zip<P, Q, T>(
    _ publisher1: P, _ publisher2: Q, _ transform: @escaping (Output, P.Output, Q.Output) -> T
  ) -> Publishers.Map<Publishers.Zip3<Self, P, Q>, T> where P: Publisher, Q: Publisher, Failure == P.Failure, P.Failure == Q.Failure {
    zip(publisher1, publisher2).map { transform($0.0, $0.1, $0.2) }
  }
  public func zip<P, Q, R>(_ publisher1: P, _ publisher2: Q, _ publisher3: R) -> Publishers.Zip4<Self, P, Q, R>
  where P: Publisher, Q: Publisher, R: Publisher, Failure == P.Failure, P.Failure == Q.Failure, Q.Failure == R.Failure {
    .init(self, publisher1, publisher2, publisher3)
  }
  public func zip<P, Q, R, T>(
    _ publisher1: P, _ publisher2: Q, _ publisher3: R, _ transform: @escaping (Output, P.Output, Q.Output, R.Output) -> T
  ) -> Publishers.Map<Publishers.Zip4<Self, P, Q, R>, T> where P: Publisher, Q: Publisher, R: Publisher, Failure == P.Failure, P.Failure == Q.Failure, Q.Failure == R.Failure {
    zip(publisher1, publisher2, publisher3).map { transform($0.0, $0.1, $0.2, $0.3) }
  }
}

// MARK: - One after the other

/// Goes on with another publisher when one has ended, and carries over the demand that is left.
private final class Succession<Downstream: Subscriber>: Junction<Downstream> {
  private var current = 0

  func follow<P: Publisher>(_ publisher: P, _ end: @escaping (Subscribers.Completion<P.Failure>) -> Void) where P.Output == Downstream.Input {
    lock()
    guard isOpen else { return unlock() }
    let index = sources.add()
    current = index
    unlock()
    start()  // the first time
    attach(
      index, publisher,
      value: { value in
        self.lock()
        if !self.sources.isDone(index) { self.push(value) }
        self.flush()
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(index) else { return self.unlock() }
        _ = self.sources.stop(index)
        self.unlock()
        end(completion)
      })
  }
  func finish(_ completion: Subscribers.Completion<Downstream.Failure>) {
    lock()
    push(completion: completion)
    flush()
  }
  override func asked(_ demand: Subscribers.Demand) {
    let source = sources[current]
    unlock()
    source?.request(demand)
  }
}

extension Publishers {
  public struct Concatenate<Prefix, Suffix>: Publisher
  where Prefix: Publisher, Suffix: Publisher, Prefix.Failure == Suffix.Failure, Prefix.Output == Suffix.Output {
    public typealias Output = Suffix.Output
    public typealias Failure = Suffix.Failure
    public let prefix: Prefix
    public let suffix: Suffix
    public init(prefix: Prefix, suffix: Suffix) { (self.prefix, self.suffix) = (prefix, suffix) }
    public func receive<S>(subscriber: S) where S: Subscriber, Suffix.Failure == S.Failure, Suffix.Output == S.Input {
      let succession = Succession(subscriber, "Concatenate")
      succession.follow(prefix) { [suffix] in
        if case .finished = $0 { succession.follow(suffix, succession.finish) } else { succession.finish($0) }
      }
    }
  }
  public struct Catch<Upstream, NewPublisher>: Publisher
  where Upstream: Publisher, NewPublisher: Publisher, Upstream.Output == NewPublisher.Output {
    public typealias Output = Upstream.Output
    public typealias Failure = NewPublisher.Failure
    public let upstream: Upstream
    public let handler: (Upstream.Failure) -> NewPublisher
    public init(upstream: Upstream, handler: @escaping (Upstream.Failure) -> NewPublisher) { (self.upstream, self.handler) = (upstream, handler) }
    public func receive<S>(subscriber: S) where S: Subscriber, NewPublisher.Failure == S.Failure, NewPublisher.Output == S.Input {
      let succession = Succession(subscriber, "Catch")
      succession.follow(upstream) { [handler] in
        switch $0 {
        case .finished: succession.finish(.finished)
        case .failure(let error): succession.follow(handler(error), succession.finish)
        }
      }
    }
  }
  public struct TryCatch<Upstream, NewPublisher>: Publisher
  where Upstream: Publisher, NewPublisher: Publisher, Upstream.Output == NewPublisher.Output {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let handler: (Upstream.Failure) throws -> NewPublisher
    public init(upstream: Upstream, handler: @escaping (Upstream.Failure) throws -> NewPublisher) { (self.upstream, self.handler) = (upstream, handler) }
    public func receive<S>(subscriber: S) where S: Subscriber, NewPublisher.Output == S.Input, S.Failure == Error {
      let succession = Succession(subscriber, "TryCatch")
      succession.follow(upstream) { [handler] in
        guard case .failure(let error) = $0 else { return succession.finish(.finished) }
        do {
          succession.follow(try handler(error)) { succession.finish($0.mapError { $0 }) }
        } catch {
          succession.finish(.failure(error))
        }
      }
    }
  }
  public struct Retry<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    /// Without a number: for ever.
    public let retries: Int?
    public init(upstream: Upstream, retries: Int?) { (self.upstream, self.retries) = (upstream, retries) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      Retrying(upstream, Succession(subscriber, "Retry"), retries).run()
    }
  }
}
/// A loop, as one publisher that fails at once after the other would fill the stack.
private final class Retrying<Upstream: Publisher, Downstream: Subscriber> where Upstream.Output == Downstream.Input, Upstream.Failure == Downstream.Failure {
  private let lock = Lock()
  private let upstream: Upstream, succession: Succession<Downstream>
  private var left: Int?
  private var isRunning = false, isAgain = false

  init(_ upstream: Upstream, _ succession: Succession<Downstream>, _ retries: Int?) {
    (self.upstream, self.succession, left) = (upstream, succession, retries)
  }
  deinit { lock.deallocate() }
  func run() {
    lock.lock()
    isAgain = true
    guard !isRunning else { return lock.unlock() }
    isRunning = true
    while isAgain {
      isAgain = false
      lock.unlock()
      succession.follow(upstream) { [self] in
        if case .failure = $0, left != 0 {
          left = left.map { $0 - 1 }
          run()
        } else {
          succession.finish($0)
        }
      }
      lock.lock()
    }
    isRunning = false
    lock.unlock()
  }
}
extension Publishers.Concatenate: Equatable where Prefix: Equatable, Suffix: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.prefix == rhs.prefix && lhs.suffix == rhs.suffix }
}
extension Publishers.Retry: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.retries == rhs.retries }
}
extension Publisher {
  public func append(_ elements: Output...) -> Publishers.Concatenate<Self, Publishers.Sequence<[Output], Failure>> { append(elements) }
  public func append<S>(_ elements: S) -> Publishers.Concatenate<Self, Publishers.Sequence<S, Failure>> where S: Sequence, Output == S.Element {
    append(Publishers.Sequence(sequence: elements))
  }
  public func append<P>(_ publisher: P) -> Publishers.Concatenate<Self, P> where P: Publisher, Failure == P.Failure, Output == P.Output {
    .init(prefix: self, suffix: publisher)
  }
  public func prepend(_ elements: Output...) -> Publishers.Concatenate<Publishers.Sequence<[Output], Failure>, Self> { prepend(elements) }
  public func prepend<S>(_ elements: S) -> Publishers.Concatenate<Publishers.Sequence<S, Failure>, Self> where S: Sequence, Output == S.Element {
    prepend(Publishers.Sequence(sequence: elements))
  }
  public func prepend<P>(_ publisher: P) -> Publishers.Concatenate<P, Self> where P: Publisher, Failure == P.Failure, Output == P.Output {
    .init(prefix: publisher, suffix: self)
  }
  public func `catch`<P>(_ handler: @escaping (Failure) -> P) -> Publishers.Catch<Self, P> where P: Publisher, Output == P.Output {
    .init(upstream: self, handler: handler)
  }
  public func tryCatch<P>(_ handler: @escaping (Failure) throws -> P) -> Publishers.TryCatch<Self, P> where P: Publisher, Output == P.Output {
    .init(upstream: self, handler: handler)
  }
  public func retry(_ retries: Int) -> Publishers.Retry<Self> { .init(upstream: self, retries: retries) }
}

// MARK: - Until another publisher has a value

extension Publishers {
  public struct DropUntilOutput<Upstream, Other>: Publisher where Upstream: Publisher, Other: Publisher, Upstream.Failure == Other.Failure {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let other: Other
    public init(upstream: Upstream, other: Other) { (self.upstream, self.other) = (upstream, other) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, Other.Failure == S.Failure {
      let gate = Gate(subscriber, "DropUntilOutput", isOpen: false)
      gate.watch(other) { gate.push(completion: .failure($0)) }
      gate.run(upstream)
    }
  }
  public struct PrefixUntilOutput<Upstream, Other>: Publisher where Upstream: Publisher, Other: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let other: Other
    public init(upstream: Upstream, other: Other) { (self.upstream, self.other) = (upstream, other) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      let gate = Gate(subscriber, "PrefixUntilOutput", isOpen: true)
      gate.watch(other) { _ in }  // UNDOCUMENTED: a failure of the other is not one of this stream
      gate.run(upstream)
    }
  }
}
/// 0 is the publisher, 1 the other one, whose first value turns the gate.
private final class Gate<Downstream: Subscriber>: Junction<Downstream> {
  private var isLetting: Bool
  private let endsStream: Bool
  init(_ downstream: Downstream, _ name: String, isOpen: Bool) {
    (isLetting, endsStream) = (isOpen, isOpen)
    super.init(downstream, name)
    sources = Sources(2)
  }
  /// `failed` is called with the lock held.
  func watch<P: Publisher>(_ other: P, _ failed: @escaping (P.Failure) -> Void) {
    start()
    attach(
      1, other,
      value: { _ in
        self.lock()
        guard !self.sources.isDone(1) else { return self.unlock() }
        let source = self.sources.stop(1)
        self.isLetting = true
        if self.endsStream { self.push(completion: .finished) }
        self.flush()
        source?.cancel()
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(1) else { return self.unlock() }
        _ = self.sources.stop(1)
        switch completion {
        case .failure(let error): failed(error)
        // UNDOCUMENTED: now the gate can never open, and nothing would ever be said.
        case .finished: if !self.isLetting { self.push(completion: .finished) }
        }
        self.flush()
      })
  }
  func run<P: Publisher>(_ upstream: P) where P.Output == Downstream.Input, P.Failure == Downstream.Failure {
    attach(
      0, upstream,
      value: { value in
        self.lock()
        guard self.isLetting else {
          // In place of this one, which nobody hears of.
          let source = self.demand == .unlimited ? nil : self.sources[0]
          self.unlock()
          source?.request(.max(1))
          return
        }
        if !self.sources.isDone(0) { self.push(value) }
        self.flush()
      },
      completion: { completion in
        self.lock()
        guard !self.sources.isDone(0) else { return self.unlock() }
        _ = self.sources.stop(0)
        self.push(completion: completion)
        self.flush()
      })
  }
  override func due(_ index: Int) -> Subscribers.Demand { index == 0 ? demand : .max(1) }
  override func asked(_ demand: Subscribers.Demand) {
    let source = sources[0]
    unlock()
    source?.request(demand)
  }
}
extension Publisher {
  public func drop<P>(untilOutputFrom publisher: P) -> Publishers.DropUntilOutput<Self, P> where P: Publisher, Failure == P.Failure {
    .init(upstream: self, other: publisher)
  }
  public func prefix<P>(untilOutputFrom publisher: P) -> Publishers.PrefixUntilOutput<Self, P> where P: Publisher {
    .init(upstream: self, other: publisher)
  }
}
extension Publishers.DropUntilOutput: Equatable where Upstream: Equatable, Other: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.other == rhs.other }
}

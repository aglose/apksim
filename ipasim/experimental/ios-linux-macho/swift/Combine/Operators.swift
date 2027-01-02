// Operators with one publisher above them that answer each value at once.

public enum Publishers {}

private func same<E>(_ error: E) -> E { error }
private func asError<E: Error>(_ error: E) -> Error { error }

// MARK: - Mapping

extension Publishers {
  public struct Map<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let transform: (Upstream.Output) -> Output
    public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output) { (self.upstream, self.transform) = (upstream, transform) }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, Upstream.Failure == S.Failure {
      upstream.subscribe(Filtering<S, Upstream.Output, Failure>(subscriber, "Map", convert: same) { [transform] in .emit(transform($0)) })
    }
  }
  public struct TryMap<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Error
    public let upstream: Upstream
    public let transform: (Upstream.Output) throws -> Output
    public init(upstream: Upstream, transform: @escaping (Upstream.Output) throws -> Output) { (self.upstream, self.transform) = (upstream, transform) }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Error {
      upstream.subscribe(Filtering<S, Upstream.Output, Upstream.Failure>(subscriber, "TryMap", convert: asError) { [transform] in .emit(try transform($0)) })
    }
  }
  public struct MapError<Upstream, Failure>: Publisher where Upstream: Publisher, Failure: Error {
    public typealias Output = Upstream.Output
    public let upstream: Upstream
    public let transform: (Upstream.Failure) -> Failure
    public init(upstream: Upstream, transform: @escaping (Upstream.Failure) -> Failure) { (self.upstream, self.transform) = (upstream, transform) }
    public init(upstream: Upstream, _ map: @escaping (Upstream.Failure) -> Failure) { self.init(upstream: upstream, transform: map) }
    public func receive<S>(subscriber: S) where Failure == S.Failure, S: Subscriber, Upstream.Output == S.Input {
      upstream.subscribe(Filtering<S, Output, Upstream.Failure>(subscriber, "MapError", convert: transform) { .emit($0) })
    }
  }
  public struct SetFailureType<Upstream, Failure>: Publisher where Upstream: Publisher, Failure: Error, Upstream.Failure == Never {
    public typealias Output = Upstream.Output
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where Failure == S.Failure, S: Subscriber, Upstream.Output == S.Input {
      upstream.subscribe(Filtering<S, Output, Never>(subscriber, "SetFailureType", convert: absurd) { .emit($0) })
    }
    public func setFailureType<E>(to failure: E.Type) -> Publishers.SetFailureType<Upstream, E> where E: Error { .init(upstream: upstream) }
  }
  public struct MapKeyPath<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let keyPath: KeyPath<Upstream.Output, Output>
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, Upstream.Failure == S.Failure {
      upstream.subscribe(Filtering<S, Upstream.Output, Failure>(subscriber, "ValueForKey", convert: same) { [keyPath] in .emit($0[keyPath: keyPath]) })
    }
  }
  public struct MapKeyPath2<Upstream, Output0, Output1>: Publisher where Upstream: Publisher {
    public typealias Output = (Output0, Output1)
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let keyPath0: KeyPath<Upstream.Output, Output0>
    public let keyPath1: KeyPath<Upstream.Output, Output1>
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == (Output0, Output1) {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Failure>(subscriber, "ValueForKeys", convert: same) { [keyPath0, keyPath1] in
          .emit(($0[keyPath: keyPath0], $0[keyPath: keyPath1]))
        })
    }
  }
  public struct MapKeyPath3<Upstream, Output0, Output1, Output2>: Publisher where Upstream: Publisher {
    public typealias Output = (Output0, Output1, Output2)
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let keyPath0: KeyPath<Upstream.Output, Output0>
    public let keyPath1: KeyPath<Upstream.Output, Output1>
    public let keyPath2: KeyPath<Upstream.Output, Output2>
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == (Output0, Output1, Output2) {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Failure>(subscriber, "ValueForKeys", convert: same) { [keyPath0, keyPath1, keyPath2] in
          .emit(($0[keyPath: keyPath0], $0[keyPath: keyPath1], $0[keyPath: keyPath2]))
        })
    }
  }
  public struct Encode<Upstream, Coder>: Publisher where Upstream: Publisher, Coder: TopLevelEncoder, Upstream.Output: Encodable {
    public typealias Failure = Error
    public typealias Output = Coder.Output
    public let upstream: Upstream
    private let encoder: Coder
    public init(upstream: Upstream, encoder: Coder) { (self.upstream, self.encoder) = (upstream, encoder) }
    public func receive<S>(subscriber: S) where S: Subscriber, Coder.Output == S.Input, S.Failure == Error {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Upstream.Failure>(subscriber, "Encode", convert: asError) { [encoder] in .emit(try encoder.encode($0)) })
    }
  }
  public struct Decode<Upstream, Output, Coder>: Publisher
  where Upstream: Publisher, Output: Decodable, Coder: TopLevelDecoder, Upstream.Output == Coder.Input {
    public typealias Failure = Error
    public let upstream: Upstream
    private let decoder: Coder
    public init(upstream: Upstream, decoder: Coder) { (self.upstream, self.decoder) = (upstream, decoder) }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Error {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Upstream.Failure>(subscriber, "Decode", convert: asError) { [decoder] in
          .emit(try decoder.decode(Output.self, from: $0))
        })
    }
  }
}
extension Publishers.SetFailureType: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.Map {
  public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.Map<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in transform(own($0)) }
  }
  public func tryMap<T>(_ transform: @escaping (Output) throws -> T) -> Publishers.TryMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in try transform(own($0)) }
  }
}
extension Publishers.TryMap {
  public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.TryMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in transform(try own($0)) }
  }
  public func tryMap<T>(_ transform: @escaping (Output) throws -> T) -> Publishers.TryMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in try transform(try own($0)) }
  }
}
extension Publisher {
  public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.Map<Self, T> { .init(upstream: self, transform: transform) }
  public func tryMap<T>(_ transform: @escaping (Output) throws -> T) -> Publishers.TryMap<Self, T> { .init(upstream: self, transform: transform) }
  public func mapError<E>(_ transform: @escaping (Failure) -> E) -> Publishers.MapError<Self, E> where E: Error { .init(upstream: self, transform: transform) }
  public func replaceNil<T>(with output: T) -> Publishers.Map<Self, T> where Output == T? { .init(upstream: self) { $0 ?? output } }
  public func map<T>(_ keyPath: KeyPath<Output, T>) -> Publishers.MapKeyPath<Self, T> { .init(upstream: self, keyPath: keyPath) }
  public func map<T0, T1>(_ keyPath0: KeyPath<Output, T0>, _ keyPath1: KeyPath<Output, T1>) -> Publishers.MapKeyPath2<Self, T0, T1> {
    .init(upstream: self, keyPath0: keyPath0, keyPath1: keyPath1)
  }
  public func map<T0, T1, T2>(
    _ keyPath0: KeyPath<Output, T0>, _ keyPath1: KeyPath<Output, T1>, _ keyPath2: KeyPath<Output, T2>
  ) -> Publishers.MapKeyPath3<Self, T0, T1, T2> {
    .init(upstream: self, keyPath0: keyPath0, keyPath1: keyPath1, keyPath2: keyPath2)
  }
  public func decode<Item, Coder>(type: Item.Type, decoder: Coder) -> Publishers.Decode<Self, Item, Coder>
  where Item: Decodable, Coder: TopLevelDecoder, Output == Coder.Input {
    .init(upstream: self, decoder: decoder)
  }
}
extension Publisher where Output: Encodable {
  public func encode<Coder>(encoder: Coder) -> Publishers.Encode<Self, Coder> where Coder: TopLevelEncoder {
    .init(upstream: self, encoder: encoder)
  }
}
extension Publisher where Failure == Never {
  public func setFailureType<E>(to failureType: E.Type) -> Publishers.SetFailureType<Self, E> where E: Error { .init(upstream: self) }
}

// MARK: - Filtering

extension Publishers {
  public struct Filter<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let isIncluded: (Upstream.Output) -> Bool
    public init(upstream: Upstream, isIncluded: @escaping (Upstream.Output) -> Bool) { (self.upstream, self.isIncluded) = (upstream, isIncluded) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Filtering<S, Output, Failure>(subscriber, "Filter", convert: same) { [isIncluded] in isIncluded($0) ? .emit($0) : .skip })
    }
  }
  public struct TryFilter<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let isIncluded: (Upstream.Output) throws -> Bool
    public init(upstream: Upstream, isIncluded: @escaping (Upstream.Output) throws -> Bool) { (self.upstream, self.isIncluded) = (upstream, isIncluded) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      upstream.subscribe(
        Filtering<S, Output, Upstream.Failure>(subscriber, "TryFilter", convert: asError) { [isIncluded] in try isIncluded($0) ? .emit($0) : .skip })
    }
  }
  public struct CompactMap<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let transform: (Upstream.Output) -> Output?
    public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output?) { (self.upstream, self.transform) = (upstream, transform) }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, Upstream.Failure == S.Failure {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Failure>(subscriber, "CompactMap", convert: same) { [transform] in transform($0).map { .emit($0) } ?? .skip })
    }
  }
  public struct TryCompactMap<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Error
    public let upstream: Upstream
    public let transform: (Upstream.Output) throws -> Output?
    public init(upstream: Upstream, transform: @escaping (Upstream.Output) throws -> Output?) { (self.upstream, self.transform) = (upstream, transform) }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Error {
      upstream.subscribe(
        Filtering<S, Upstream.Output, Upstream.Failure>(subscriber, "TryCompactMap", convert: asError) { [transform] in
          try transform($0).map { .emit($0) } ?? .skip
        })
    }
  }
  public struct RemoveDuplicates<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Output, Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output, Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      let last = Box<Output?>(nil)
      upstream.subscribe(
        Filtering<S, Output, Failure>(subscriber, "RemoveDuplicates", convert: same) { [predicate] in
          if let old = last.value, predicate(old, $0) { return .skip }
          last.value = $0
          return .emit($0)
        })
    }
  }
  public struct TryRemoveDuplicates<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Output, Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output, Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      let last = Box<Output?>(nil)
      upstream.subscribe(
        Filtering<S, Output, Upstream.Failure>(subscriber, "TryRemoveDuplicates", convert: asError) { [predicate] in
          if let old = last.value, try predicate(old, $0) { return .skip }
          last.value = $0
          return .emit($0)
        })
    }
  }
}
extension Publishers.Filter {
  public func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.Filter<Upstream> {
    .init(upstream: upstream) { [own = self.isIncluded] in own($0) && isIncluded($0) }
  }
  public func tryFilter(_ isIncluded: @escaping (Output) throws -> Bool) -> Publishers.TryFilter<Upstream> {
    .init(upstream: upstream) { [own = self.isIncluded] in try own($0) && isIncluded($0) }
  }
}
extension Publishers.TryFilter {
  public func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.TryFilter<Upstream> {
    .init(upstream: upstream) { [own = self.isIncluded] in try own($0) && isIncluded($0) }
  }
  public func tryFilter(_ isIncluded: @escaping (Output) throws -> Bool) -> Publishers.TryFilter<Upstream> {
    .init(upstream: upstream) { [own = self.isIncluded] in try own($0) && isIncluded($0) }
  }
}
extension Publishers.CompactMap {
  public func compactMap<T>(_ transform: @escaping (Output) -> T?) -> Publishers.CompactMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in own($0).flatMap(transform) }
  }
  public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.CompactMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in own($0).map(transform) }
  }
}
extension Publishers.TryCompactMap {
  public func compactMap<T>(_ transform: @escaping (Output) throws -> T?) -> Publishers.TryCompactMap<Upstream, T> {
    .init(upstream: upstream) { [own = self.transform] in try own($0).flatMap(transform) }
  }
}
extension Publisher {
  public func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.Filter<Self> { .init(upstream: self, isIncluded: isIncluded) }
  public func tryFilter(_ isIncluded: @escaping (Output) throws -> Bool) -> Publishers.TryFilter<Self> { .init(upstream: self, isIncluded: isIncluded) }
  public func compactMap<T>(_ transform: @escaping (Output) -> T?) -> Publishers.CompactMap<Self, T> { .init(upstream: self, transform: transform) }
  public func tryCompactMap<T>(_ transform: @escaping (Output) throws -> T?) -> Publishers.TryCompactMap<Self, T> {
    .init(upstream: self, transform: transform)
  }
  public func removeDuplicates(by predicate: @escaping (Output, Output) -> Bool) -> Publishers.RemoveDuplicates<Self> {
    .init(upstream: self, predicate: predicate)
  }
  public func tryRemoveDuplicates(by predicate: @escaping (Output, Output) throws -> Bool) -> Publishers.TryRemoveDuplicates<Self> {
    .init(upstream: self, predicate: predicate)
  }
}
extension Publisher where Output: Equatable {
  public func removeDuplicates() -> Publishers.RemoveDuplicates<Self> { .init(upstream: self, predicate: ==) }
}

// MARK: - Scan

extension Publishers {
  public struct Scan<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let initialResult: Output
    public let nextPartialResult: (Output, Upstream.Output) -> Output
    public init(upstream: Upstream, initialResult: Output, nextPartialResult: @escaping (Output, Upstream.Output) -> Output) {
      (self.upstream, self.initialResult, self.nextPartialResult) = (upstream, initialResult, nextPartialResult)
    }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, Upstream.Failure == S.Failure {
      let result = Box(initialResult)
      upstream.subscribe(
        Filtering<S, Upstream.Output, Failure>(subscriber, "Scan", convert: same) { [nextPartialResult] in
          result.value = nextPartialResult(result.value, $0)
          return .emit(result.value)
        })
    }
  }
  public struct TryScan<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Error
    public let upstream: Upstream
    public let initialResult: Output
    public let nextPartialResult: (Output, Upstream.Output) throws -> Output
    public init(upstream: Upstream, initialResult: Output, nextPartialResult: @escaping (Output, Upstream.Output) throws -> Output) {
      (self.upstream, self.initialResult, self.nextPartialResult) = (upstream, initialResult, nextPartialResult)
    }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Error {
      let result = Box(initialResult)
      upstream.subscribe(
        Filtering<S, Upstream.Output, Upstream.Failure>(subscriber, "TryScan", convert: asError) { [nextPartialResult] in
          result.value = try nextPartialResult(result.value, $0)
          return .emit(result.value)
        })
    }
  }
}
extension Publisher {
  public func scan<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) -> T) -> Publishers.Scan<Self, T> {
    .init(upstream: self, initialResult: initialResult, nextPartialResult: nextPartialResult)
  }
  public func tryScan<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) throws -> T) -> Publishers.TryScan<Self, T> {
    .init(upstream: self, initialResult: initialResult, nextPartialResult: nextPartialResult)
  }
}

// MARK: - Parts of the stream

extension Publishers {
  public struct Output<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let range: CountableRange<Int>
    public init(upstream: Upstream, range: CountableRange<Int>) { (self.upstream, self.range) = (upstream, range) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      guard !range.isEmpty else {
        subscriber.receive(subscription: Subscriptions.empty)
        return subscriber.receive(completion: .finished)
      }
      let index = Box(0)
      upstream.subscribe(
        Filtering<S, Output, Failure>(subscriber, "Prefix", convert: same) { [range] in
          defer { index.value += 1 }
          if index.value == range.upperBound - 1 { return .last($0) }
          return index.value >= range.lowerBound ? .emit($0) : .skip
        })
    }
  }
  public struct Drop<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let count: Int
    public init(upstream: Upstream, count: Int) { (self.upstream, self.count) = (upstream, count) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      let left = Box(count)
      upstream.subscribe(
        Filtering<S, Output, Failure>(subscriber, "Drop", convert: same) {
          guard left.value > 0 else { return .emit($0) }
          left.value -= 1
          return .skip
        })
    }
  }
  public struct PrefixWhile<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(Filtering<S, Output, Failure>(subscriber, "PrefixWhile", convert: same) { [predicate] in predicate($0) ? .emit($0) : .finish })
    }
  }
  public struct TryPrefixWhile<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      upstream.subscribe(
        Filtering<S, Output, Upstream.Failure>(subscriber, "TryPrefixWhile", convert: asError) { [predicate] in try predicate($0) ? .emit($0) : .finish })
    }
  }
  public struct DropWhile<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      let isDropping = Box(true)
      upstream.subscribe(
        Filtering<S, Output, Failure>(subscriber, "DropWhile", convert: same) { [predicate] in
          if isDropping.value { isDropping.value = predicate($0) }
          return isDropping.value ? .skip : .emit($0)
        })
    }
  }
  public struct TryDropWhile<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      let isDropping = Box(true)
      upstream.subscribe(
        Filtering<S, Output, Upstream.Failure>(subscriber, "TryDropWhile", convert: asError) { [predicate] in
          if isDropping.value { isDropping.value = try predicate($0) }
          return isDropping.value ? .skip : .emit($0)
        })
    }
  }
}
extension Publishers.Output: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.range == rhs.range }
}
extension Publishers.Drop: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.count == rhs.count }
}
extension Publisher {
  public func output(at index: Int) -> Publishers.Output<Self> { output(in: index...index) }
  public func output<R>(in range: R) -> Publishers.Output<Self> where R: RangeExpression, R.Bound == Int {
    .init(upstream: self, range: range.relative(to: 0..<Int.max))
  }
  public func prefix(_ maxLength: Int) -> Publishers.Output<Self> { output(in: ..<maxLength) }
  public func prefix(while predicate: @escaping (Output) -> Bool) -> Publishers.PrefixWhile<Self> { .init(upstream: self, predicate: predicate) }
  public func tryPrefix(while predicate: @escaping (Output) throws -> Bool) -> Publishers.TryPrefixWhile<Self> { .init(upstream: self, predicate: predicate) }
  public func dropFirst(_ count: Int = 1) -> Publishers.Drop<Self> { .init(upstream: self, count: count) }
  public func drop(while predicate: @escaping (Output) -> Bool) -> Publishers.DropWhile<Self> { .init(upstream: self, predicate: predicate) }
  public func tryDrop(while predicate: @escaping (Output) throws -> Bool) -> Publishers.TryDropWhile<Self> { .init(upstream: self, predicate: predicate) }
}

// MARK: - One value of all

extension Publisher {
  /// Reads the stream into `state`. `step` answers whether that is enough; `result` is what is said then, or at the end.
  fileprivate func reduce<S: Subscriber, State>(
    _ subscriber: S, _ name: String, _ state: State, _ step: @escaping (inout State, Output) -> Bool, _ result: @escaping (State) -> S.Input?
  ) where S.Failure == Failure {
    let box = Box(state)
    subscribe(Reducing<S, Output, Failure>(subscriber, name, convert: same, step: { step(&box.value, $0) }, result: { result(box.value) }))
  }
  fileprivate func tryReduce<S: Subscriber, State>(
    _ subscriber: S, _ name: String, _ state: State, _ step: @escaping (inout State, Output) throws -> Bool, _ result: @escaping (State) -> S.Input?
  ) where S.Failure == Error {
    let box = Box(state)
    subscribe(Reducing<S, Output, Failure>(subscriber, name, convert: asError, step: { try step(&box.value, $0) }, result: { result(box.value) }))
  }
}

extension Publishers {
  public struct Reduce<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let initial: Output
    public let nextPartialResult: (Output, Upstream.Output) -> Output
    public init(upstream: Upstream, initial: Output, nextPartialResult: @escaping (Output, Upstream.Output) -> Output) {
      (self.upstream, self.initial, self.nextPartialResult) = (upstream, initial, nextPartialResult)
    }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, Upstream.Failure == S.Failure {
      upstream.reduce(subscriber, "Reduce", initial, { [nextPartialResult] in $0 = nextPartialResult($0, $1); return false }, { $0 })
    }
  }
  public struct TryReduce<Upstream, Output>: Publisher where Upstream: Publisher {
    public typealias Failure = Error
    public let upstream: Upstream
    public let initial: Output
    public let nextPartialResult: (Output, Upstream.Output) throws -> Output
    public init(upstream: Upstream, initial: Output, nextPartialResult: @escaping (Output, Upstream.Output) throws -> Output) {
      (self.upstream, self.initial, self.nextPartialResult) = (upstream, initial, nextPartialResult)
    }
    public func receive<S>(subscriber: S) where Output == S.Input, S: Subscriber, S.Failure == Error {
      upstream.tryReduce(subscriber, "TryReduce", initial, { [nextPartialResult] in $0 = try nextPartialResult($0, $1); return false }, { $0 })
    }
  }
  public struct Collect<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = [Upstream.Output]
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == [Upstream.Output] {
      upstream.reduce(subscriber, "Collect", [], { $0.append($1); return false }, { $0 })
    }
  }
  public struct Count<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Int
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Int {
      upstream.reduce(subscriber, "Count", 0, { count, _ in count += 1; return false }, { $0 })
    }
  }
  public struct IgnoreOutput<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Never
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Never {
      upstream.reduce(subscriber, "IgnoreOutput", (), { _, _ in false }, { nil })
    }
  }
  public struct First<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.reduce(subscriber, "First", Output?.none, { $0 = $1; return true }, { $0 })
    }
  }
  public struct FirstWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.reduce(
        subscriber, "FirstWhere", Output?.none,
        { [predicate] in
          guard predicate($1) else { return false }
          $0 = $1
          return true
        }, { $0 })
    }
  }
  public struct TryFirstWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      upstream.tryReduce(
        subscriber, "TryFirstWhere", Output?.none,
        { [predicate] in
          guard try predicate($1) else { return false }
          $0 = $1
          return true
        }, { $0 })
    }
  }
  public struct Last<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public init(upstream: Upstream) { self.upstream = upstream }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.reduce(subscriber, "Last", Output?.none, { $0 = $1; return false }, { $0 })
    }
  }
  public struct LastWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.reduce(subscriber, "LastWhere", Output?.none, { [predicate] in if predicate($1) { $0 = $1 }; return false }, { $0 })
    }
  }
  public struct TryLastWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      upstream.tryReduce(subscriber, "TryLastWhere", Output?.none, { [predicate] in if try predicate($1) { $0 = $1 }; return false }, { $0 })
    }
  }
  /// The value that no later one is after, in the order of the closure: a maximum, or a minimum with the closure turned around.
  public struct Comparison<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let areInIncreasingOrder: (Upstream.Output, Upstream.Output) -> Bool
    public init(upstream: Upstream, areInIncreasingOrder: @escaping (Upstream.Output, Upstream.Output) -> Bool) {
      (self.upstream, self.areInIncreasingOrder) = (upstream, areInIncreasingOrder)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.reduce(
        subscriber, "Comparison", Output?.none,
        { [areInIncreasingOrder] in
          if let best = $0, !areInIncreasingOrder(best, $1) { return false }
          $0 = $1
          return false
        }, { $0 })
    }
  }
  public struct TryComparison<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Error
    public let upstream: Upstream
    public let areInIncreasingOrder: (Upstream.Output, Upstream.Output) throws -> Bool
    public init(upstream: Upstream, areInIncreasingOrder: @escaping (Upstream.Output, Upstream.Output) throws -> Bool) {
      (self.upstream, self.areInIncreasingOrder) = (upstream, areInIncreasingOrder)
    }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Error {
      upstream.tryReduce(
        subscriber, "TryComparison", Output?.none,
        { [areInIncreasingOrder] in
          if let best = $0, try !areInIncreasingOrder(best, $1) { return false }
          $0 = $1
          return false
        }, { $0 })
    }
  }
  public struct Contains<Upstream>: Publisher where Upstream: Publisher, Upstream.Output: Equatable {
    public typealias Output = Bool
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let output: Upstream.Output
    public init(upstream: Upstream, output: Upstream.Output) { (self.upstream, self.output) = (upstream, output) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Bool {
      upstream.reduce(subscriber, "Contains", false, { [output] in $0 = $1 == output; return $0 }, { $0 })
    }
  }
  public struct ContainsWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Bool
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Upstream.Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Upstream.Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Bool {
      upstream.reduce(subscriber, "ContainsWhere", false, { [predicate] in $0 = predicate($1); return $0 }, { $0 })
    }
  }
  public struct TryContainsWhere<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Bool
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Upstream.Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Upstream.Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, S.Failure == Error, S.Input == Bool {
      upstream.tryReduce(subscriber, "TryContainsWhere", false, { [predicate] in $0 = try predicate($1); return $0 }, { $0 })
    }
  }
  public struct AllSatisfy<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Bool
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Upstream.Output) -> Bool
    public init(upstream: Upstream, predicate: @escaping (Upstream.Output) -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == Bool {
      upstream.reduce(subscriber, "AllSatisfy", true, { [predicate] in $0 = predicate($1); return !$0 }, { $0 })
    }
  }
  public struct TryAllSatisfy<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Bool
    public typealias Failure = Error
    public let upstream: Upstream
    public let predicate: (Upstream.Output) throws -> Bool
    public init(upstream: Upstream, predicate: @escaping (Upstream.Output) throws -> Bool) { (self.upstream, self.predicate) = (upstream, predicate) }
    public func receive<S>(subscriber: S) where S: Subscriber, S.Failure == Error, S.Input == Bool {
      upstream.tryReduce(subscriber, "TryAllSatisfy", true, { [predicate] in $0 = try predicate($1); return !$0 }, { $0 })
    }
  }
}
extension Publishers.Collect: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.Count: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.IgnoreOutput: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.First: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.Last: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream }
}
extension Publishers.Contains: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.output == rhs.output }
}
extension Publisher {
  public func reduce<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) -> T) -> Publishers.Reduce<Self, T> {
    .init(upstream: self, initial: initialResult, nextPartialResult: nextPartialResult)
  }
  public func tryReduce<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) throws -> T) -> Publishers.TryReduce<Self, T> {
    .init(upstream: self, initial: initialResult, nextPartialResult: nextPartialResult)
  }
  public func collect() -> Publishers.Collect<Self> { .init(upstream: self) }
  public func count() -> Publishers.Count<Self> { .init(upstream: self) }
  public func ignoreOutput() -> Publishers.IgnoreOutput<Self> { .init(upstream: self) }
  public func first() -> Publishers.First<Self> { .init(upstream: self) }
  public func first(where predicate: @escaping (Output) -> Bool) -> Publishers.FirstWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func tryFirst(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryFirstWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func last() -> Publishers.Last<Self> { .init(upstream: self) }
  public func last(where predicate: @escaping (Output) -> Bool) -> Publishers.LastWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func tryLast(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryLastWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func max(by areInIncreasingOrder: @escaping (Output, Output) -> Bool) -> Publishers.Comparison<Self> {
    .init(upstream: self, areInIncreasingOrder: areInIncreasingOrder)
  }
  public func tryMax(by areInIncreasingOrder: @escaping (Output, Output) throws -> Bool) -> Publishers.TryComparison<Self> {
    .init(upstream: self, areInIncreasingOrder: areInIncreasingOrder)
  }
  public func min(by areInIncreasingOrder: @escaping (Output, Output) -> Bool) -> Publishers.Comparison<Self> {
    .init(upstream: self) { areInIncreasingOrder($1, $0) }
  }
  public func tryMin(by areInIncreasingOrder: @escaping (Output, Output) throws -> Bool) -> Publishers.TryComparison<Self> {
    .init(upstream: self) { try areInIncreasingOrder($1, $0) }
  }
  public func contains(where predicate: @escaping (Output) -> Bool) -> Publishers.ContainsWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func tryContains(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryContainsWhere<Self> { .init(upstream: self, predicate: predicate) }
  public func allSatisfy(_ predicate: @escaping (Output) -> Bool) -> Publishers.AllSatisfy<Self> { .init(upstream: self, predicate: predicate) }
  public func tryAllSatisfy(_ predicate: @escaping (Output) throws -> Bool) -> Publishers.TryAllSatisfy<Self> { .init(upstream: self, predicate: predicate) }
}
extension Publisher where Output: Comparable {
  public func max() -> Publishers.Comparison<Self> { max(by: <) }
  public func min() -> Publishers.Comparison<Self> { min(by: <) }
}
extension Publisher where Output: Equatable {
  public func contains(_ output: Output) -> Publishers.Contains<Self> { .init(upstream: self, output: output) }
}

// MARK: - Groups

extension Publishers {
  public struct CollectByCount<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = [Upstream.Output]
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let count: Int
    public init(upstream: Upstream, count: Int) { (self.upstream, self.count) = (upstream, count) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, S.Input == [Upstream.Output] {
      upstream.subscribe(Grouping(subscriber, count))
    }
  }
}
extension Publishers.CollectByCount: Equatable where Upstream: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.count == rhs.count }
}
private final class Grouping<Downstream: Subscriber, Element>: Stage<Downstream, Element, Downstream.Failure> where Downstream.Input == [Element] {
  private let count: Int
  private var group: [Element] = []
  init(_ downstream: Downstream, _ count: Int) {
    precondition(count > 0, "A group cannot be empty")
    self.count = count
    super.init(downstream, "CollectByCount")
  }
  override func request(_ demand: Subscribers.Demand) { super.request(demand * count) }
  override func receive(_ input: Element) -> Subscribers.Demand {
    group.append(input)
    guard group.count == count, let (downstream, _) = active else { return .none }
    let full = group
    group = []
    return downstream.receive(full) * count
  }
  override func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    guard let (downstream, _) = end() else { return }
    // It is wanted: the publisher above was asked for more than it had.
    if case .finished = completion, !group.isEmpty { _ = downstream.receive(group) }
    downstream.receive(completion: completion)
  }
}
extension Publisher {
  public func collect(_ count: Int) -> Publishers.CollectByCount<Self> { .init(upstream: self, count: count) }
}

// MARK: - A value in place of an end

extension Publishers {
  public struct ReplaceEmpty<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let output: Output
    public init(upstream: Upstream, output: Output) { (self.upstream, self.output) = (upstream, output) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Failure == S.Failure, Upstream.Output == S.Input {
      upstream.subscribe(
        Substituting<S, Failure>(subscriber, "ReplaceEmpty") { [output] in
          if case .finished = $0, $1 { (output, .finished) } else { (nil, $0) }
        })
    }
  }
  public struct ReplaceError<Upstream>: Publisher where Upstream: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Never
    public let upstream: Upstream
    public let output: Output
    public init(upstream: Upstream, output: Output) { (self.upstream, self.output) = (upstream, output) }
    public func receive<S>(subscriber: S) where S: Subscriber, Upstream.Output == S.Input, S.Failure == Never {
      upstream.subscribe(
        Substituting<S, Upstream.Failure>(subscriber, "ReplaceError") { [output] completion, _ in
          if case .failure = completion { (output, .finished) } else { (nil, .finished) }
        })
    }
  }
}
extension Publishers.ReplaceEmpty: Equatable where Upstream: Equatable, Upstream.Output: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.output == rhs.output }
}
extension Publishers.ReplaceError: Equatable where Upstream: Equatable, Upstream.Output: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool { lhs.upstream == rhs.upstream && lhs.output == rhs.output }
}
private final class Substituting<Downstream: Subscriber, Failure: Error>: Relay<Downstream, Downstream.Input, Failure> {
  typealias End = (last: Downstream.Input?, completion: Subscribers.Completion<Downstream.Failure>)
  private let end: (Subscribers.Completion<Failure>, _ isEmpty: Bool) -> End
  private var isEmpty = true
  /// What is to be said when somebody wants it.
  private var pending: End?

  init(_ downstream: Downstream, _ name: String, end: @escaping (Subscribers.Completion<Failure>, Bool) -> End) {
    self.end = end
    super.init(downstream, name)
  }
  override func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    lock()
    isEmpty = false
    push(input)
    flush()
    return .none
  }
  override func finished(_ completion: Subscribers.Completion<Failure>) {
    say(end(completion, isEmpty))
  }
  private func say(_ end: End) {
    if end.last != nil, demand == 0 {
      pending = end
      return unlock()
    }
    if let last = end.last { push(last) }
    push(completion: end.completion)
    flush()
  }
  override func asked(_ demand: Subscribers.Demand) {
    guard let end = pending else { return super.asked(demand) }
    pending = nil
    say(end)
  }
}
extension Publisher {
  public func replaceEmpty(with output: Output) -> Publishers.ReplaceEmpty<Self> { .init(upstream: self, output: output) }
  public func replaceError(with output: Output) -> Publishers.ReplaceError<Self> { .init(upstream: self, output: output) }
}

/// The error that somebody without errors has.
private func absurd<E>(_ never: Never) -> E {}

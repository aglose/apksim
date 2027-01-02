// The operators of Just, Optional.Publisher and Result.Publisher, which know their answer at once, and those of Publishers.Sequence, which make
// a sequence of a sequence. An app that calls map on one of these calls the function here, not the one of Publisher.

// MARK: - Just

extension Just where Output: Comparable {
  public func min() -> Just<Output> { self }
  public func max() -> Just<Output> { self }
}
extension Just where Output: Equatable {
  public func contains(_ output: Output) -> Just<Bool> { Just<Bool>(self.output == output) }
  public func removeDuplicates() -> Just<Output> { self }
}
extension Just {
  public func allSatisfy(_ predicate: (Output) -> Bool) -> Just<Bool> { Just<Bool>(predicate(output)) }
  public func tryAllSatisfy(_ predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher { .init(Result { try predicate(output) }) }
  public func collect() -> Just<[Output]> { Just<[Output]>([output]) }
  public func compactMap<T>(_ transform: (Output) -> T?) -> Optional<T>.Publisher { .init(transform(output)) }
  public func min(by areInIncreasingOrder: (Output, Output) -> Bool) -> Just<Output> { self }
  public func max(by areInIncreasingOrder: (Output, Output) -> Bool) -> Just<Output> { self }
  public func prepend(_ elements: Output...) -> Publishers.Sequence<[Output], Never> { .init(sequence: elements + [output]) }
  public func prepend<S>(_ elements: S) -> Publishers.Sequence<[Output], Never> where Output == S.Element, S: Sequence {
    .init(sequence: elements + [output])
  }
  public func append(_ elements: Output...) -> Publishers.Sequence<[Output], Never> { .init(sequence: [output] + elements) }
  public func append<S>(_ elements: S) -> Publishers.Sequence<[Output], Never> where Output == S.Element, S: Sequence {
    .init(sequence: [output] + elements)
  }
  public func contains(where predicate: (Output) -> Bool) -> Just<Bool> { Just<Bool>(predicate(output)) }
  public func tryContains(where predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher { .init(Result { try predicate(output) }) }
  public func count() -> Just<Int> { Just<Int>(1) }
  public func dropFirst(_ count: Int = 1) -> Optional<Output>.Publisher { .init(count > 0 ? nil : output) }
  public func drop(while predicate: (Output) -> Bool) -> Optional<Output>.Publisher { .init(predicate(output) ? nil : output) }
  public func first() -> Just<Output> { self }
  public func first(where predicate: (Output) -> Bool) -> Optional<Output>.Publisher { filter(predicate) }
  public func last() -> Just<Output> { self }
  public func last(where predicate: (Output) -> Bool) -> Optional<Output>.Publisher { filter(predicate) }
  public func filter(_ isIncluded: (Output) -> Bool) -> Optional<Output>.Publisher { .init(isIncluded(output) ? output : nil) }
  public func ignoreOutput() -> Empty<Output, Never> { .init() }
  public func map<T>(_ transform: (Output) -> T) -> Just<T> { Just<T>(transform(output)) }
  public func tryMap<T>(_ transform: (Output) throws -> T) -> Result<T, Error>.Publisher { .init(Result { try transform(output) }) }
  public func mapError<E>(_ transform: (Never) -> E) -> Result<Output, E>.Publisher where E: Error { .init(.success(output)) }
  public func output(at index: Int) -> Optional<Output>.Publisher { .init(index == 0 ? output : nil) }
  public func output<R>(in range: R) -> Optional<Output>.Publisher where R: RangeExpression, R.Bound == Int {
    .init(range.relative(to: 0..<Int.max).contains(0) ? output : nil)
  }
  public func prefix(_ maxLength: Int) -> Optional<Output>.Publisher { .init(maxLength > 0 ? output : nil) }
  public func prefix(while predicate: (Output) -> Bool) -> Optional<Output>.Publisher { filter(predicate) }
  public func reduce<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Result<T, Never>.Publisher {
    .init(.success(nextPartialResult(initialResult, output)))
  }
  public func tryReduce<T>(_ initialResult: T, _ nextPartialResult: (T, Output) throws -> T) -> Result<T, Error>.Publisher {
    .init(Result { try nextPartialResult(initialResult, output) })
  }
  public func removeDuplicates(by predicate: (Output, Output) -> Bool) -> Just<Output> { self }
  public func tryRemoveDuplicates(by predicate: (Output, Output) throws -> Bool) -> Result<Output, Error>.Publisher { .init(.success(output)) }
  public func replaceError(with output: Output) -> Just<Output> { self }
  public func replaceEmpty(with output: Output) -> Just<Output> { self }
  public func retry(_ times: Int) -> Just<Output> { self }
  public func scan<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Result<T, Never>.Publisher { reduce(initialResult, nextPartialResult) }
  public func tryScan<T>(_ initialResult: T, _ nextPartialResult: (T, Output) throws -> T) -> Result<T, Error>.Publisher {
    tryReduce(initialResult, nextPartialResult)
  }
  public func setFailureType<E>(to failureType: E.Type) -> Result<Output, E>.Publisher where E: Error { .init(.success(output)) }
}

// MARK: - Optional

// UNDOCUMENTED: without a value these answer what the operators of Publisher answer for an empty stream: no elements, 0, false, true.

extension Optional.Publisher where Wrapped: Equatable {
  public func contains(_ output: Output) -> Optional<Bool>.Publisher { .init(self.output == output) }
  public func removeDuplicates() -> Optional<Wrapped>.Publisher { self }
}
extension Optional.Publisher where Wrapped: Comparable {
  public func min() -> Optional<Wrapped>.Publisher { self }
  public func max() -> Optional<Wrapped>.Publisher { self }
}
extension Optional.Publisher {
  public func allSatisfy(_ predicate: (Output) -> Bool) -> Optional<Bool>.Publisher { .init(output.map(predicate) ?? true) }
  public func collect() -> Optional<[Output]>.Publisher { .init(output.map { [$0] } ?? []) }
  public func compactMap<T>(_ transform: (Output) -> T?) -> Optional<T>.Publisher { .init(output.flatMap(transform)) }
  public func min(by areInIncreasingOrder: (Output, Output) -> Bool) -> Optional<Wrapped>.Publisher { self }
  public func max(by areInIncreasingOrder: (Output, Output) -> Bool) -> Optional<Wrapped>.Publisher { self }
  public func contains(where predicate: (Output) -> Bool) -> Optional<Bool>.Publisher { .init(output.map(predicate) ?? false) }
  public func count() -> Optional<Int>.Publisher { .init(output == nil ? 0 : 1) }
  public func dropFirst(_ count: Int = 1) -> Optional<Wrapped>.Publisher { count > 0 ? .init(nil) : self }
  public func drop(while predicate: (Output) -> Bool) -> Optional<Wrapped>.Publisher { .init(output.flatMap { predicate($0) ? nil : $0 }) }
  public func first() -> Optional<Wrapped>.Publisher { self }
  public func first(where predicate: (Output) -> Bool) -> Optional<Wrapped>.Publisher { filter(predicate) }
  public func last() -> Optional<Wrapped>.Publisher { self }
  public func last(where predicate: (Output) -> Bool) -> Optional<Wrapped>.Publisher { filter(predicate) }
  public func filter(_ isIncluded: (Output) -> Bool) -> Optional<Wrapped>.Publisher { .init(output.flatMap { isIncluded($0) ? $0 : nil }) }
  public func ignoreOutput() -> Empty<Output, Failure> { .init() }
  public func map<T>(_ transform: (Output) -> T) -> Optional<T>.Publisher { .init(output.map(transform)) }
  public func output(at index: Int) -> Optional<Wrapped>.Publisher { index == 0 ? self : .init(nil) }
  public func output<R>(in range: R) -> Optional<Wrapped>.Publisher where R: RangeExpression, R.Bound == Int {
    range.relative(to: 0..<Int.max).contains(0) ? self : .init(nil)
  }
  public func prefix(_ maxLength: Int) -> Optional<Wrapped>.Publisher { maxLength > 0 ? self : .init(nil) }
  public func prefix(while predicate: (Output) -> Bool) -> Optional<Wrapped>.Publisher { filter(predicate) }
  public func reduce<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Optional<T>.Publisher {
    .init(output.map { nextPartialResult(initialResult, $0) } ?? initialResult)
  }
  public func scan<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Optional<T>.Publisher {
    .init(output.map { nextPartialResult(initialResult, $0) })
  }
  public func removeDuplicates(by predicate: (Output, Output) -> Bool) -> Optional<Wrapped>.Publisher { self }
  public func replaceError(with output: Output) -> Optional<Wrapped>.Publisher { self }
  public func replaceEmpty(with output: Output) -> Just<Wrapped> { Just(self.output ?? output) }
  public func retry(_ times: Int) -> Optional<Wrapped>.Publisher { self }
}

// MARK: - Result

extension Result {
  fileprivate func tryMap<T>(_ transform: (Success) throws -> T) -> Result<T, Error> { Result<T, Error> { try transform(try get()) } }
}
extension Result.Publisher where Output: Equatable {
  public func contains(_ output: Output) -> Result<Bool, Failure>.Publisher { .init(result.map { $0 == output }) }
  public func removeDuplicates() -> Result<Output, Failure>.Publisher { self }
}
extension Result.Publisher where Output: Comparable {
  public func min() -> Result<Output, Failure>.Publisher { self }
  public func max() -> Result<Output, Failure>.Publisher { self }
}
extension Result.Publisher where Failure == Never {
  public func setFailureType<E>(to failureType: E.Type) -> Result<Output, E>.Publisher where E: Error {
    switch result { case .success(let value): .init(.success(value)) }
  }
}
extension Result.Publisher {
  public func allSatisfy(_ predicate: (Output) -> Bool) -> Result<Bool, Failure>.Publisher { .init(result.map(predicate)) }
  public func tryAllSatisfy(_ predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher { .init(result.tryMap(predicate)) }
  public func collect() -> Result<[Output], Failure>.Publisher { .init(result.map { [$0] }) }
  public func min(by areInIncreasingOrder: (Output, Output) -> Bool) -> Result<Output, Failure>.Publisher { self }
  public func tryMin(by areInIncreasingOrder: (Output, Output) throws -> Bool) -> Result<Output, Error>.Publisher { .init(result.tryMap { $0 }) }
  public func max(by areInIncreasingOrder: (Output, Output) -> Bool) -> Result<Output, Failure>.Publisher { self }
  public func tryMax(by areInIncreasingOrder: (Output, Output) throws -> Bool) -> Result<Output, Error>.Publisher { .init(result.tryMap { $0 }) }
  public func contains(where predicate: (Output) -> Bool) -> Result<Bool, Failure>.Publisher { .init(result.map(predicate)) }
  public func tryContains(where predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher { .init(result.tryMap(predicate)) }
  public func count() -> Result<Int, Failure>.Publisher { .init(result.map { _ in 1 }) }
  public func first() -> Result<Output, Failure>.Publisher { self }
  public func last() -> Result<Output, Failure>.Publisher { self }
  // UNDOCUMENTED: a failure is lost here, as an Empty cannot say it.
  public func ignoreOutput() -> Empty<Output, Failure> { .init() }
  public func map<T>(_ transform: (Output) -> T) -> Result<T, Failure>.Publisher { .init(result.map(transform)) }
  public func tryMap<T>(_ transform: (Output) throws -> T) -> Result<T, Error>.Publisher { .init(result.tryMap(transform)) }
  public func mapError<E>(_ transform: (Failure) -> E) -> Result<Output, E>.Publisher where E: Error { .init(result.mapError(transform)) }
  public func reduce<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Result<T, Failure>.Publisher {
    .init(result.map { nextPartialResult(initialResult, $0) })
  }
  public func tryReduce<T>(_ initialResult: T, _ nextPartialResult: (T, Output) throws -> T) -> Result<T, Error>.Publisher {
    .init(result.tryMap { try nextPartialResult(initialResult, $0) })
  }
  public func removeDuplicates(by predicate: (Output, Output) -> Bool) -> Result<Output, Failure>.Publisher { self }
  public func tryRemoveDuplicates(by predicate: (Output, Output) throws -> Bool) -> Result<Output, Error>.Publisher { .init(result.tryMap { $0 }) }
  public func replaceError(with output: Output) -> Result<Output, Never>.Publisher {
    switch result {
    case .success(let value): .init(.success(value))
    case .failure: .init(.success(output))
    }
  }
  public func replaceEmpty(with output: Output) -> Result<Output, Failure>.Publisher { self }
  public func retry(_ times: Int) -> Result<Output, Failure>.Publisher { self }
  public func scan<T>(_ initialResult: T, _ nextPartialResult: (T, Output) -> T) -> Result<T, Failure>.Publisher { reduce(initialResult, nextPartialResult) }
  public func tryScan<T>(_ initialResult: T, _ nextPartialResult: (T, Output) throws -> T) -> Result<T, Error>.Publisher {
    tryReduce(initialResult, nextPartialResult)
  }
}

// MARK: - Sequence

extension Publishers.Sequence {
  public func allSatisfy(_ predicate: (Output) -> Bool) -> Result<Bool, Failure>.Publisher { .init(.success(sequence.allSatisfy(predicate))) }
  public func tryAllSatisfy(_ predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher { .init(Result { try sequence.allSatisfy(predicate) }) }
  public func collect() -> Result<[Output], Failure>.Publisher { .init(.success(Array(sequence))) }
  public func compactMap<T>(_ transform: (Output) -> T?) -> Publishers.Sequence<[T], Failure> { .init(sequence: sequence.compactMap(transform)) }
  public func contains(where predicate: (Output) -> Bool) -> Result<Bool, Failure>.Publisher { .init(.success(sequence.contains(where: predicate))) }
  public func tryContains(where predicate: (Output) throws -> Bool) -> Result<Bool, Error>.Publisher {
    .init(Result { try sequence.contains(where: predicate) })
  }
  public func drop(while predicate: (Elements.Element) -> Bool) -> Publishers.Sequence<DropWhileSequence<Elements>, Failure> {
    .init(sequence: sequence.drop(while: predicate))
  }
  public func dropFirst(_ count: Int = 1) -> Publishers.Sequence<DropFirstSequence<Elements>, Failure> { .init(sequence: sequence.dropFirst(count)) }
  public func filter(_ isIncluded: (Output) -> Bool) -> Publishers.Sequence<[Output], Failure> { .init(sequence: sequence.filter(isIncluded)) }
  public func ignoreOutput() -> Empty<Output, Failure> { .init() }
  public func map<T>(_ transform: (Elements.Element) -> T) -> Publishers.Sequence<[T], Failure> { .init(sequence: sequence.map(transform)) }
  public func prefix(_ maxLength: Int) -> Publishers.Sequence<PrefixSequence<Elements>, Failure> { .init(sequence: sequence.prefix(maxLength)) }
  public func prefix(while predicate: (Elements.Element) -> Bool) -> Publishers.Sequence<[Elements.Element], Failure> {
    .init(sequence: sequence.prefix(while: predicate))
  }
  public func reduce<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) -> T) -> Result<T, Failure>.Publisher {
    .init(.success(sequence.reduce(initialResult, nextPartialResult)))
  }
  public func tryReduce<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) throws -> T) -> Result<T, Error>.Publisher {
    .init(Result { try sequence.reduce(initialResult, nextPartialResult) })
  }
  public func replaceNil<T>(with output: T) -> Publishers.Sequence<[Output], Failure> where Elements.Element == T? {
    .init(sequence: sequence.map { $0 ?? output })
  }
  public func scan<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) -> T) -> Publishers.Sequence<[T], Failure> {
    var result = initialResult
    return .init(
      sequence: sequence.map {
        result = nextPartialResult(result, $0)
        return result
      })
  }
  public func setFailureType<E>(to error: E.Type) -> Publishers.Sequence<Elements, E> where E: Error { .init(sequence: sequence) }
}
extension Publishers.Sequence where Elements.Element: Equatable {
  public func removeDuplicates() -> Publishers.Sequence<[Output], Failure> {
    var last: Output?
    return .init(
      sequence: sequence.filter { value in
        defer { last = value }
        return value != last
      })
  }
  public func contains(_ output: Elements.Element) -> Result<Bool, Failure>.Publisher { .init(.success(sequence.contains(output))) }
}
extension Publishers.Sequence where Failure == Never, Elements.Element: Comparable {
  public func min() -> Optional<Output>.Publisher { .init(sequence.min()) }
  public func max() -> Optional<Output>.Publisher { .init(sequence.max()) }
}
extension Publishers.Sequence where Failure == Never {
  public func min(by areInIncreasingOrder: (Output, Output) -> Bool) -> Optional<Output>.Publisher { .init(sequence.min(by: areInIncreasingOrder)) }
  public func max(by areInIncreasingOrder: (Output, Output) -> Bool) -> Optional<Output>.Publisher { .init(sequence.max(by: areInIncreasingOrder)) }
  public func first(where predicate: (Output) -> Bool) -> Optional<Output>.Publisher { .init(sequence.first(where: predicate)) }
}
extension Publishers.Sequence where Elements: Collection, Failure == Never {
  public func first() -> Optional<Output>.Publisher { .init(sequence.first) }
  public func output(at index: Elements.Index) -> Optional<Output>.Publisher { .init(sequence.indices.contains(index) ? sequence[index] : nil) }
}
extension Publishers.Sequence where Elements: Collection {
  public func count() -> Result<Int, Failure>.Publisher { .init(.success(sequence.count)) }
  public func output(in range: Range<Elements.Index>) -> Publishers.Sequence<[Output], Failure> { .init(sequence: Array(sequence[range])) }
}
extension Publishers.Sequence where Elements: BidirectionalCollection, Failure == Never {
  public func last() -> Optional<Output>.Publisher { .init(sequence.last) }
  public func last(where predicate: (Output) -> Bool) -> Optional<Output>.Publisher { .init(sequence.last(where: predicate)) }
}
extension Publishers.Sequence where Elements: RandomAccessCollection {
  public func count() -> Result<Int, Failure>.Publisher { .init(.success(sequence.count)) }
  public func output(in range: Range<Elements.Index>) -> Publishers.Sequence<[Output], Failure> { .init(sequence: Array(sequence[range])) }
}
extension Publishers.Sequence where Elements: RandomAccessCollection, Failure == Never {
  public func output(at index: Elements.Index) -> Optional<Output>.Publisher { .init(sequence.indices.contains(index) ? sequence[index] : nil) }
  public func count() -> Just<Int> { Just(sequence.count) }
}
extension Publishers.Sequence where Elements: RangeReplaceableCollection {
  public func prepend(_ elements: Output...) -> Publishers.Sequence<Elements, Failure> { prepend(elements) }
  public func prepend<S>(_ elements: S) -> Publishers.Sequence<Elements, Failure> where S: Sequence, Elements.Element == S.Element {
    var all = Elements(elements)
    all.append(contentsOf: sequence)
    return .init(sequence: all)
  }
  public func prepend(_ publisher: Publishers.Sequence<Elements, Failure>) -> Publishers.Sequence<Elements, Failure> { publisher.append(sequence) }
  public func append(_ elements: Output...) -> Publishers.Sequence<Elements, Failure> { append(elements) }
  public func append<S>(_ elements: S) -> Publishers.Sequence<Elements, Failure> where S: Sequence, Elements.Element == S.Element {
    var all = sequence
    all.append(contentsOf: elements)
    return .init(sequence: all)
  }
  public func append(_ publisher: Publishers.Sequence<Elements, Failure>) -> Publishers.Sequence<Elements, Failure> { append(publisher.sequence) }
}

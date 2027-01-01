// The queries of Swift's concurrency, from the public documentation. Each runs the framework's own query.
import CoreLocation
import Foundation
import HealthKit

public protocol HKAsyncQuery {
  associatedtype Output
  func result(for healthStore: HKHealthStore) async throws -> Output
}
public protocol HKAsyncSequenceQuery {
  associatedtype Sequence: AsyncSequence
  func results(for healthStore: HKHealthStore) -> Sequence
}

public struct HKSamplePredicate<Sample: HKSample>: Hashable, @unchecked Sendable {
  public let sampleType: HKSampleType
  public nonisolated(unsafe) let nsPredicate: NSPredicate?
  init(_ sampleType: HKSampleType, _ predicate: NSPredicate?) { (self.sampleType, nsPredicate) = (sampleType, predicate) }
  var descriptor: HKQueryDescriptor { HKQueryDescriptor(sampleType: sampleType, predicate: nsPredicate) }
}
extension HKSamplePredicate where Sample == HKSample {
  public static func sample(type sampleType: HKSampleType, predicate: NSPredicate? = nil) -> HKSamplePredicate<HKSample> { .init(sampleType, predicate) }
}
extension HKSamplePredicate where Sample == HKQuantitySample {
  public static func quantitySample(type quantityType: HKQuantityType, predicate: NSPredicate? = nil) -> HKSamplePredicate<HKQuantitySample> {
    .init(quantityType, predicate)
  }
  var quantityType: HKQuantityType { sampleType as! HKQuantityType }
}
extension HKSamplePredicate where Sample == HKCategorySample {
  public static func categorySample(type categoryType: HKCategoryType, predicate: NSPredicate? = nil) -> HKSamplePredicate<HKCategorySample> {
    .init(categoryType, predicate)
  }
}
extension HKSamplePredicate where Sample == HKCorrelation {
  public static func correlation(type correlationType: HKCorrelationType, predicate: NSPredicate? = nil) -> HKSamplePredicate<HKCorrelation> {
    .init(correlationType, predicate)
  }
}
extension HKSamplePredicate where Sample == HKWorkout {
  public static func workout(_ predicate: NSPredicate? = nil) -> HKSamplePredicate<HKWorkout> { .init(HKObjectType.workoutType(), predicate) }
}
extension HKSamplePredicate where Sample == HKWorkoutRoute {
  public static func workoutRoute(_ predicate: NSPredicate? = nil) -> HKSamplePredicate<HKWorkoutRoute> { .init(HKSeriesType.workoutRoute(), predicate) }
}

// A query that ends with its first answer, and that ends when the task that waits is cancelled.
private final class Waiting<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<T, any Error>?
  private var query: HKQuery?
  private var over = false
  func start(_ store: HKHealthStore, _ c: CheckedContinuation<T, any Error>, _ q: HKQuery) {
    lock.lock()
    guard !over else { lock.unlock(); return c.resume(throwing: CancellationError()) }
    (continuation, query) = (c, q)
    lock.unlock()
    store.execute(q)
  }
  func end(_ result: Result<T, any Error>) {
    lock.lock()
    let c = continuation
    (continuation, over) = (nil, true)
    lock.unlock()
    c?.resume(with: result)
  }
  func cancel(_ store: HKHealthStore) {
    lock.lock()
    let q = query
    lock.unlock()
    if let q { store.stop(q) }
    end(.failure(CancellationError()))
  }
}
private func once<T>(_ store: HKHealthStore, _ make: (@escaping (T?, (any Error)?) -> Void) -> HKQuery) async throws -> T {
  let w = Waiting<T>()
  return try await withTaskCancellationHandler {
    try await withCheckedThrowingContinuation { c in
      w.start(store, c, make { value, error in
        if let value { w.end(.success(value)) } else { w.end(.failure(error ?? HKError(.errorNoData))) }
      })
    }
  } onCancel: { w.cancel(store) }
}
// One that goes on: `make` gives what is to be called with each value, an error, or neither at the end.
private func stream<T>(_ store: HKHealthStore, _ make: @escaping (@escaping (T?, (any Error)?, Bool) -> Void) -> HKQuery) -> AsyncThrowingStream<T, any Error> {
  AsyncThrowingStream { c in
    let query = make { value, error, last in
      if let value { c.yield(value) }
      if let error { c.finish(throwing: error) } else if last { c.finish() }
    }
    c.onTermination = { _ in store.stop(query) }
    store.execute(query)
  }
}

public struct HKSampleQueryDescriptor<Sample: HKSample>: HKAsyncQuery, @unchecked Sendable {
  public var predicates: [HKSamplePredicate<Sample>]
  public var sortDescriptors: [SortDescriptor<Sample>]
  public var limit: Int?
  public init(predicates: [HKSamplePredicate<Sample>], sortDescriptors: [SortDescriptor<Sample>], limit: Int? = nil) {
    (self.predicates, self.sortDescriptors, self.limit) = (predicates, sortDescriptors, limit)
  }
  public func result(for healthStore: HKHealthStore) async throws -> [Sample] {
    try await once(healthStore) { done in
      HKSampleQuery(queryDescriptors: predicates.map(\.descriptor), limit: limit ?? HKObjectQueryNoLimit,
                    sortDescriptors: sortDescriptors.map { NSSortDescriptor($0) }) { done($1 as? [Sample], $2) }
    }
  }
}

public struct HKSourceQueryDescriptor<Sample: HKSample>: HKAsyncQuery, @unchecked Sendable {
  public var predicate: HKSamplePredicate<Sample>
  public init(predicate: HKSamplePredicate<Sample>) { self.predicate = predicate }
  public func result(for healthStore: HKHealthStore) async throws -> [HKSource] {
    try await once(healthStore) { done in
      HKSourceQuery(sampleType: predicate.sampleType, samplePredicate: predicate.nsPredicate) { done($1.map(Array.init), $2) }
    }
  }
}

public struct HKAnchoredObjectQueryDescriptor<Sample: HKSample>: HKAsyncQuery, HKAsyncSequenceQuery, @unchecked Sendable {
  public struct Result: @unchecked Sendable {
    public let addedSamples: [Sample]
    public let deletedObjects: [HKDeletedObject]
    public let newAnchor: HKQueryAnchor
  }
  public struct Results: AsyncSequence {
    public typealias Element = Result
    public struct Iterator: AsyncIteratorProtocol {
      var base: AsyncThrowingStream<Result, any Error>.Iterator
      public mutating func next() async throws -> Result? { try await base.next() }
    }
    let stream: AsyncThrowingStream<Result, any Error>
    public func makeAsyncIterator() -> Iterator { .init(base: stream.makeAsyncIterator()) }
  }
  public var predicates: [HKSamplePredicate<Sample>]
  public var anchor: HKQueryAnchor?
  public var limit: Int?
  public init(predicates: [HKSamplePredicate<Sample>], anchor: HKQueryAnchor?, limit: Int? = nil) {
    (self.predicates, self.anchor, self.limit) = (predicates, anchor, limit)
  }
  private func query(_ f: @escaping (Result?, (any Error)?) -> Void) -> HKAnchoredObjectQuery {
    HKAnchoredObjectQuery(queryDescriptors: predicates.map(\.descriptor), anchor: anchor, limit: limit ?? HKObjectQueryNoLimit) { _, added, deleted, new, error in
      f(new.map { Result(addedSamples: added as? [Sample] ?? [], deletedObjects: deleted ?? [], newAnchor: $0) }, error)
    }
  }
  public func result(for healthStore: HKHealthStore) async throws -> Result { try await once(healthStore, query) }
  public func results(for healthStore: HKHealthStore) -> Results {
    .init(stream: stream(healthStore) { f in
      let q = query { f($0, $1, false) }
      q.updateHandler = { _, added, deleted, new, error in
        f(new.map { Result(addedSamples: added as? [Sample] ?? [], deletedObjects: deleted ?? [], newAnchor: $0) }, error, false)
      }
      return q
    })
  }
}

public struct HKStatisticsQueryDescriptor: HKAsyncQuery, @unchecked Sendable {
  public var predicate: HKSamplePredicate<HKQuantitySample>
  public var options: HKStatisticsOptions
  public init(predicate: HKSamplePredicate<HKQuantitySample>, options: HKStatisticsOptions) { (self.predicate, self.options) = (predicate, options) }
  // Nil where no sample matches, for which the query itself has an error.
  public func result(for healthStore: HKHealthStore) async throws -> HKStatistics? {
    do {
      return try await once(healthStore) { done in
        HKStatisticsQuery(quantityType: predicate.quantityType, quantitySamplePredicate: predicate.nsPredicate, options: options) { done($1, $2) }
      } as HKStatistics
    } catch let error as HKError where error.code == .errorNoData { return nil }
  }
}

public struct HKStatisticsCollectionQueryDescriptor: HKAsyncQuery, HKAsyncSequenceQuery, @unchecked Sendable {
  public struct Result: @unchecked Sendable {
    public let statisticsCollection: HKStatisticsCollection
    public let updatedStatistics: [HKStatistics]?
  }
  public struct Results: AsyncSequence {
    public typealias Element = Result
    public struct Iterator: AsyncIteratorProtocol {
      var base: AsyncThrowingStream<Result, any Error>.Iterator
      public mutating func next() async throws -> Result? { try await base.next() }
    }
    let stream: AsyncThrowingStream<Result, any Error>
    public func makeAsyncIterator() -> Iterator { .init(base: stream.makeAsyncIterator()) }
  }
  public var predicate: HKSamplePredicate<HKQuantitySample>
  public var options: HKStatisticsOptions
  public var anchorDate: Date
  public var intervalComponents: DateComponents
  public init(predicate: HKSamplePredicate<HKQuantitySample>, options: HKStatisticsOptions, anchorDate: Date, intervalComponents: DateComponents) {
    (self.predicate, self.options, self.anchorDate, self.intervalComponents) = (predicate, options, anchorDate, intervalComponents)
  }
  private var query: HKStatisticsCollectionQuery {
    HKStatisticsCollectionQuery(quantityType: predicate.quantityType, quantitySamplePredicate: predicate.nsPredicate, options: options,
                                anchorDate: anchorDate, intervalComponents: intervalComponents)
  }
  public func result(for healthStore: HKHealthStore) async throws -> HKStatisticsCollection {
    try await once(healthStore) { done in
      let q = query
      q.initialResultsHandler = { done($1, $2) }
      return q
    }
  }
  public func results(for healthStore: HKHealthStore) -> Results {
    .init(stream: stream(healthStore) { f in
      let q = query
      q.initialResultsHandler = { f($1.map { Result(statisticsCollection: $0, updatedStatistics: nil) }, $2, false) }
      q.statisticsUpdateHandler = { _, one, all, error in
        f(all.map { Result(statisticsCollection: $0, updatedStatistics: one.map { [$0] }) }, error, false)
      }
      return q
    })
  }
}

public struct HKActivitySummaryQueryDescriptor: HKAsyncQuery, HKAsyncSequenceQuery, @unchecked Sendable {
  public struct Results: AsyncSequence {
    public typealias Element = [HKActivitySummary]
    public struct Iterator: AsyncIteratorProtocol {
      var base: AsyncThrowingStream<[HKActivitySummary], any Error>.Iterator
      public mutating func next() async throws -> [HKActivitySummary]? { try await base.next() }
    }
    let stream: AsyncThrowingStream<[HKActivitySummary], any Error>
    public func makeAsyncIterator() -> Iterator { .init(base: stream.makeAsyncIterator()) }
  }
  public var predicate: NSPredicate?
  public init(predicate: NSPredicate?) { self.predicate = predicate }
  public func result(for healthStore: HKHealthStore) async throws -> [HKActivitySummary] {
    try await once(healthStore) { done in HKActivitySummaryQuery(predicate: predicate) { done($1, $2) } }
  }
  public func results(for healthStore: HKHealthStore) -> Results {
    .init(stream: stream(healthStore) { f in
      let q = HKActivitySummaryQuery(predicate: predicate) { f($1, $2, false) }
      q.updateHandler = { f($1, $2, false) }
      return q
    })
  }
}

public struct HKQuantitySeriesSampleQueryDescriptor: HKAsyncSequenceQuery, @unchecked Sendable {
  public struct Options: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let includeSample = Options(rawValue: 1)
    public static let orderByQuantitySampleStartDate = Options(rawValue: 2)
  }
  public struct Result: Hashable, @unchecked Sendable {
    public let quantity: HKQuantity
    public let dateInterval: DateInterval
    public let sample: HKQuantitySample?
  }
  public struct Results: AsyncSequence {
    public typealias Element = Result
    public struct Iterator: AsyncIteratorProtocol {
      var base: AsyncThrowingStream<Result, any Error>.Iterator
      public mutating func next() async throws -> Result? { try await base.next() }
    }
    let stream: AsyncThrowingStream<Result, any Error>
    public func makeAsyncIterator() -> Iterator { .init(base: stream.makeAsyncIterator()) }
  }
  public var predicate: HKSamplePredicate<HKQuantitySample>
  public var options: Options
  public init(predicate: HKSamplePredicate<HKQuantitySample>, options: Options = []) { (self.predicate, self.options) = (predicate, options) }
  public func results(for healthStore: HKHealthStore) -> Results {
    .init(stream: stream(healthStore) { f in
      let q = HKQuantitySeriesSampleQuery(quantityType: predicate.quantityType, predicate: predicate.nsPredicate) { _, quantity, interval, sample, done, error in
        var one: Result?
        if let quantity, let interval { one = Result(quantity: quantity, dateInterval: interval, sample: sample) }
        f(one, error, done)
      }
      q.includeSample = options.contains(.includeSample)
      q.orderByQuantitySampleStartDate = options.contains(.orderByQuantitySampleStartDate)
      return q
    })
  }
}

public struct HKWorkoutRouteQueryDescriptor: HKAsyncSequenceQuery, @unchecked Sendable {
  public struct Results: AsyncSequence {
    public typealias Element = CLLocation
    public struct Iterator: AsyncIteratorProtocol {
      var base: AsyncThrowingStream<[CLLocation], any Error>.Iterator
      var waiting: ArraySlice<CLLocation> = []
      public mutating func next() async throws -> CLLocation? {
        while waiting.isEmpty {
          guard let more = try await base.next() else { return nil }
          waiting = more[...]
        }
        return waiting.removeFirst()
      }
    }
    let stream: AsyncThrowingStream<[CLLocation], any Error>
    public func makeAsyncIterator() -> Iterator { .init(base: stream.makeAsyncIterator()) }
  }
  public var workoutRoute: HKWorkoutRoute
  public init(_ workoutRoute: HKWorkoutRoute) { self.workoutRoute = workoutRoute }
  public func results(for healthStore: HKHealthStore) -> Results {
    .init(stream: stream(healthStore) { f in HKWorkoutRouteQuery(route: workoutRoute) { f($1, $3, $2) } })
  }
}

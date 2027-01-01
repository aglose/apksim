// The events of a player's item as asynchronous sequences.
import AVFoundation
import Foundation

/// Hears kinds of events of one publisher, and hands on what comes: each event once, also one that is of two of the kinds.
private final class Ear: NSObject, AVMetricEventStreamSubscriber, @unchecked Sendable {
  private let stream = AVMetricEventStream()
  private let tell: (AVMetricEvent, any AVMetricEventStreamPublisher) -> Void
  init(_ publisher: any AVMetricEventStreamPublisher, _ kinds: [AVMetricEvent.Type], on queue: DispatchQueue, tell: @escaping (AVMetricEvent, any AVMetricEventStreamPublisher) -> Void) {
    self.tell = tell
    super.init()
    stream.setSubscriber(self, queue: queue)  // which it does not keep
    for kind in kinds { stream.subscribe(toMetricEvent: kind) }
    stream.add(publisher)
  }
  func publisher(_ publisher: any AVMetricEventStreamPublisher, didReceive event: AVMetricEvent) { tell(event, publisher) }
}
private struct Source: @unchecked Sendable {
  let publisher: any AVMetricEventStreamPublisher
  let kind: AVMetricEvent.Type
}
private struct Pair: @unchecked Sendable {
  let event: AVMetricEvent
  let publisher: any AVMetricEventStreamPublisher
}
/// The events of all these from now on, in the order in which they happen. It has no end of its own.
private func events(_ sources: [Source]) -> AsyncStream<Pair> {
  AsyncStream { to in
    let queue = DispatchQueue(label: "dev.apksim.metrics")
    var ears: [Ear] = []
    for (i, s) in sources.enumerated() where !sources[..<i].contains(where: { $0.publisher === s.publisher }) {
      ears.append(Ear(s.publisher, sources.filter { $0.publisher === s.publisher }.map(\.kind), on: queue) { to.yield(Pair(event: $0, publisher: $1)) })
    }
    to.onTermination = { [ears] _ in withExtendedLifetime(ears) {} }
  }
}

/// Events of one kind. Each one comes with who has it, as in the merged ones, for which Apple's example shows it. UNDOCUMENTED: that these are the same.
@available(iOS 18.0, *)
public struct AVMetrics<MetricEvent: AVMetricEvent>: AsyncSequence, Sendable {
  public typealias Element = (MetricEvent, any AVMetricEventStreamPublisher)
  fileprivate let source: Source
  public struct AsyncIterator: AsyncIteratorProtocol {
    fileprivate var rest: AsyncStream<Pair>.Iterator
    public mutating func next() async -> Element? {
      while let p = await rest.next() { if let e = p.event as? MetricEvent { return (e, p.publisher) } }
      return nil
    }
  }
  public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(rest: events([source]).makeAsyncIterator()) }

  public func chronologicalMerge<OtherSecondMetric: AVMetricEvent, each MetricEventPack: AVMetricEvent>(
    with secondMetric: AVMetrics<OtherSecondMetric>, _ metrics: repeat AVMetrics<each MetricEventPack>
  ) -> AVMergedMetrics<MetricEvent, OtherSecondMetric, repeat each MetricEventPack> {
    var all = [source, secondMetric.source]
    repeat all.append((each metrics).source)
    return AVMergedMetrics(sources: all)
  }
}

@available(iOS 18.0, *)
public struct AVMergedMetrics<MetricEvent1: AVMetricEvent, MetricEvent2: AVMetricEvent, each MetricEventPack: AVMetricEvent>: AsyncSequence {
  public typealias Element = (AVMetricEvent, any AVMetricEventStreamPublisher)
  fileprivate let sources: [Source]
  public struct AsyncIterator: AsyncIteratorProtocol {
    fileprivate var rest: AsyncStream<Pair>.Iterator
    public mutating func next() async -> Element? { await rest.next().map { ($0.event, $0.publisher) } }
  }
  public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(rest: events(sources).makeAsyncIterator()) }
}

@available(iOS 18.0, *)
extension AVMetricEventStreamPublisher {
  public func metrics<MetricEvent: AVMetricEvent>(forType metricType: MetricEvent.Type) -> AVMetrics<MetricEvent> { AVMetrics(source: Source(publisher: self, kind: metricType)) }
  public func allMetrics() -> AVMetrics<AVMetricEvent> { metrics(forType: AVMetricEvent.self) }
}

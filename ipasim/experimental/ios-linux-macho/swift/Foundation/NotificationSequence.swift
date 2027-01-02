// The notifications of a center as an asynchronous sequence, as documented. It keeps those that arrive while nobody waits.
@available(iOS 15.0, *)
extension NotificationCenter {
  public final class Notifications: AsyncSequence, @unchecked Sendable {
    public typealias Element = Notification
    private let stream: AsyncStream<Notification>

    fileprivate init(center: NotificationCenter, name: Notification.Name, object: AnyObject?) {
      stream = AsyncStream { continuation in
        nonisolated(unsafe) let token = center.addObserver(forName: name, object: object, queue: nil) { continuation.yield($0) }
        continuation.onTermination = { _ in center.removeObserver(token) }
      }
    }
    public func makeAsyncIterator() -> Iterator { Iterator(base: stream.makeAsyncIterator()) }

    public struct Iterator: AsyncIteratorProtocol {
      fileprivate var base: AsyncStream<Notification>.Iterator
      public mutating func next() async -> Notification? { await base.next() }
    }
  }

  public func notifications(named name: Notification.Name, object: AnyObject? = nil) -> Notifications {
    Notifications(center: self, name: name, object: object)
  }
}

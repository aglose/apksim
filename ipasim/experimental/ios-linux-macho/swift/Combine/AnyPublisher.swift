/// A publisher whose type nobody has to know.
@frozen public struct AnyPublisher<Output, Failure>: Publisher, CustomStringConvertible, CustomPlaygroundDisplayConvertible where Failure: Error {
  // LAYOUT: one reference. Apps make PublisherBox themselves: its name and that it is a generic class are among what they import.
  @usableFromInline let box: PublisherBoxBase<Output, Failure>

  @inlinable public init<P>(_ publisher: P) where Output == P.Output, Failure == P.Failure, P: Publisher {
    if let erased = publisher as? AnyPublisher<Output, Failure> {
      box = erased.box
    } else {
      box = PublisherBox(publisher)
    }
  }
  public func receive<S>(subscriber: S) where S: Subscriber, Failure == S.Failure, Output == S.Input { box.receive(subscriber: subscriber) }
  public var description: String { "AnyPublisher" }
  public var playgroundDescription: Any { description }
}

@_fixed_layout @usableFromInline class PublisherBoxBase<Output, Failure: Error> {
  @inlinable init() {}
  @usableFromInline func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input { abstract() }
}
@_fixed_layout @usableFromInline final class PublisherBox<Base: Publisher>: PublisherBoxBase<Base.Output, Base.Failure> {
  @usableFromInline let base: Base
  @inlinable init(_ base: Base) {
    self.base = base
    super.init()
  }
  @usableFromInline override func receive<S: Subscriber>(subscriber: S) where Base.Failure == S.Failure, Base.Output == S.Input {
    base.receive(subscriber: subscriber)
  }
}

extension Publisher {
  public func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> { AnyPublisher(self) }
}

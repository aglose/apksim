import Combine
import Foundation

struct Place: Decodable, Identifiable, Hashable {
    enum Kind: String, Decodable, CaseIterable { case lake, mountain, city }

    let id: Int
    let name: String
    let kind: Kind
    let kilometers: Double
    let heights: [Double]
    let founded: Int?

    var distance: Measurement<UnitLength> { Measurement(value: kilometers, unit: .kilometers) }
}

protocol PlacesProviding {
    func all() -> AnyPublisher<[Place], Error>
    func place(_ id: Place.ID) -> AnyPublisher<Place, Error>
}

enum PlacesError: LocalizedError {
    case unknown(Place.ID)

    var errorDescription: String? {
        switch self {
        case .unknown(let id): String(localized: "error.unknown \(id)", comment: "The number of a place that is not in the list")
        }
    }
}

final class BundledPlaces: PlacesProviding {
    private lazy var shared: AnyPublisher<[Place], Error> = URLSession.shared
        .dataTaskPublisher(for: Bundle.main.url(forResource: "places", withExtension: "json")!)
        .map(\.data)
        .decode(type: [Place].self, decoder: JSONDecoder())
        .delay(for: .milliseconds(150), scheduler: DispatchQueue.global())
        .share(replay: 1)
        .eraseToAnyPublisher()

    func all() -> AnyPublisher<[Place], Error> { shared }

    func place(_ id: Place.ID) -> AnyPublisher<Place, Error> {
        all().tryMap { places in
            guard let place = places.first(where: { $0.id == id }) else { throw PlacesError.unknown(id) }
            return place
        }
        .eraseToAnyPublisher()
    }
}

struct NoPlaces: PlacesProviding {
    func all() -> AnyPublisher<[Place], Error> { Empty().eraseToAnyPublisher() }
    func place(_ id: Place.ID) -> AnyPublisher<Place, Error> { Fail(error: PlacesError.unknown(id)).eraseToAnyPublisher() }
}

extension Publisher {
    func share(replay count: Int) -> AnyPublisher<Output, Failure> {
        multicast { ReplaySubject<Output, Failure>(count) }.autoconnect().eraseToAnyPublisher()
    }
}

/// Keeps the last values for who comes later, which none of Combine's own subjects does with a completion.
final class ReplaySubject<Output, Failure: Error>: Subject {
    private var buffer: [Output] = []
    private var completion: Subscribers.Completion<Failure>?
    private var inners: [Inner] = []
    private let count: Int
    private let lock = NSRecursiveLock()

    init(_ count: Int) { self.count = count }

    func send(subscription: any Subscription) { subscription.request(.unlimited) }

    func send(_ value: Output) {
        lock.withLock {
            guard completion == nil else { return }
            buffer = (buffer + [value]).suffix(count)
            inners.forEach { $0.offer(value) }
        }
    }

    func send(completion: Subscribers.Completion<Failure>) {
        lock.withLock {
            self.completion = completion
            inners.forEach { $0.finish(completion) }
            inners = []
        }
    }

    func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Failure {
        lock.withLock {
            let inner = Inner(AnySubscriber(subscriber), waiting: buffer, completion: completion)
            if completion == nil { inners.append(inner) }
            subscriber.receive(subscription: inner)
        }
    }

    private final class Inner: Subscription {
        private var subscriber: AnySubscriber<Output, Failure>?
        private var waiting: [Output]
        private var completion: Subscribers.Completion<Failure>?
        private var demand = Subscribers.Demand.none

        init(_ subscriber: AnySubscriber<Output, Failure>, waiting: [Output], completion: Subscribers.Completion<Failure>?) {
            self.subscriber = subscriber
            self.waiting = waiting
            self.completion = completion
        }

        func offer(_ value: Output) {
            waiting.append(value)
            drain()
        }

        func finish(_ completion: Subscribers.Completion<Failure>) {
            self.completion = completion
            drain()
        }

        func request(_ more: Subscribers.Demand) {
            demand += more
            drain()
        }

        func cancel() { subscriber = nil }

        private func drain() {
            while demand > 0, !waiting.isEmpty, let subscriber {
                demand -= 1
                demand += subscriber.receive(waiting.removeFirst())
            }
            if waiting.isEmpty, let completion, let subscriber {
                self.subscriber = nil
                subscriber.receive(completion: completion)
            }
        }
    }
}

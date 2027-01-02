import Combine
import SwiftUI

struct Dependencies {
    var places: any PlacesProviding
    var journal: Journal
    var preferences: Preferences

    static let live: Dependencies = {
        let preferences = Preferences(defaults: .standard)
        return Dependencies(places: BundledPlaces(), journal: Journal(defaults: .standard), preferences: preferences)
    }()
}

private struct DependenciesKey: EnvironmentKey {
    static let defaultValue = Dependencies(places: NoPlaces(), journal: Journal(defaults: UserDefaults(suiteName: "preview")!),
                                           preferences: Preferences(defaults: UserDefaults(suiteName: "preview")!))
}

extension EnvironmentValues {
    var dependencies: Dependencies {
        get { self[DependenciesKey.self] }
        set { self[DependenciesKey.self] = newValue }
    }
}

final class Preferences: ObservableObject {
    enum Unit: String, CaseIterable, Identifiable {
        case kilometers, miles
        var id: Self { self }
        var length: UnitLength { self == .kilometers ? .kilometers : .miles }
    }

    @Published var unit: Unit
    @Published var largeText: Bool
    private var cancellables: Set<AnyCancellable> = []

    init(defaults: UserDefaults) {
        unit = defaults.string(forKey: "unit").flatMap(Unit.init) ?? .kilometers
        largeText = defaults.bool(forKey: "largeText")
        $unit.dropFirst().map(\.rawValue).sink { defaults.set($0, forKey: "unit") }.store(in: &cancellables)
        $largeText.dropFirst().removeDuplicates().sink { defaults.set($0, forKey: "largeText") }.store(in: &cancellables)
    }
}

/// The places somebody has been to, with a note for each. Everybody who shows them listens to `entries`.
final class Journal {
    struct Entry: Codable, Equatable {
        var visitedAt: Date
        var note: String
    }

    var entries: AnyPublisher<[Place.ID: Entry], Never> { subject.eraseToAnyPublisher() }
    private let subject: CurrentValueSubject<[Place.ID: Entry], Never>
    private var saving: AnyCancellable?

    init(defaults: UserDefaults) {
        let saved = defaults.data(forKey: "journal").flatMap { try? JSONDecoder().decode([Place.ID: Entry].self, from: $0) }
        subject = CurrentValueSubject(saved ?? [:])
        saving = subject
            .dropFirst()
            .encode(encoder: JSONEncoder())
            .sink(receiveCompletion: { _ in }, receiveValue: { defaults.set($0, forKey: "journal") })
    }

    func toggle(_ id: Place.ID, now: Date = .now) {
        if subject.value.removeValue(forKey: id) == nil { subject.value[id] = Entry(visitedAt: now, note: "") }
    }

    func note(_ text: String, for id: Place.ID) { subject.value[id]?.note = text }
}

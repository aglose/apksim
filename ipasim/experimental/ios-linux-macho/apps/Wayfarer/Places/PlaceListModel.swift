import Combine
import Foundation

final class PlaceListModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        let place: Place
        let isVisited: Bool
        var id: Place.ID { place.id }
    }
    enum State: Equatable { case loading, rows([Row]), failed(String) }

    @Published var query = ""
    @Published var kind: Place.Kind?
    @Published private(set) var state = State.loading
    @Published private(set) var searches = 0
    private let places: any PlacesProviding
    private let journal: Journal
    private var cancellables: Set<AnyCancellable> = []

    init(places: any PlacesProviding, journal: Journal) {
        self.places = places
        self.journal = journal
        let typed = $query
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .removeDuplicates()
            .share()
        typed.dropFirst().scan(0) { n, _ in n + 1 }.assign(to: &$searches)
        places.all()
            .combineLatest(typed.prepend("").setFailureType(to: Error.self), $kind.setFailureType(to: Error.self), journal.entries.setFailureType(to: Error.self))
            .map { places, query, kind, entries in
                State.rows(places
                    .filter { kind == nil || $0.kind == kind }
                    .filter { query.isEmpty || $0.name.localizedStandardContains(query) }
                    .map { Row(place: $0, isVisited: entries[$0.id] != nil) })
            }
            .catch { Just(State.failed($0.localizedDescription)) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$state)
    }

    func toggle(_ row: Row) { journal.toggle(row.id) }
}

final class PlaceDetailModel: ObservableObject {
    @Published private(set) var place: Place?
    @Published private(set) var problem: String?
    @Published private(set) var entry: Journal.Entry?
    @Published var note = ""
    let id: Place.ID
    private let journal: Journal
    private var cancellables: Set<AnyCancellable> = []

    init(id: Place.ID, places: any PlacesProviding, journal: Journal) {
        self.id = id
        self.journal = journal
        places.place(id)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                if case .failure(let error) = completion { self?.problem = error.localizedDescription }
            } receiveValue: { [weak self] in self?.place = $0 }
            .store(in: &cancellables)
        journal.entries.map { $0[id] }.removeDuplicates().assign(to: &$entry)
        note = entry?.note ?? ""
        $note.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { journal.note($0, for: id) }
            .store(in: &cancellables)
    }

    func toggleVisited() { journal.toggle(id) }
}

final class JournalModel: ObservableObject {
    struct Item: Identifiable {
        let place: Place
        let entry: Journal.Entry
        var id: Place.ID { place.id }
    }

    @Published private(set) var items: [Item] = []
    var kilometers: Double { items.map(\.place.kilometers).reduce(0, +) }

    init(places: any PlacesProviding, journal: Journal) {
        Publishers.CombineLatest(places.all().replaceError(with: []), journal.entries)
            .map { places, entries in
                places.compactMap { place in entries[place.id].map { Item(place: place, entry: $0) } }.sorted { $0.entry.visitedAt < $1.entry.visitedAt }
            }
            .receive(on: DispatchQueue.main)
            .assign(to: &$items)
    }
}

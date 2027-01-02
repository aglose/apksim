import Combine
import Foundation

struct Quote: Decodable, Identifiable, Sendable {
    let symbol: String
    let price: Double
    let change: Double
    var id: String { symbol }
}

struct Details: Decodable, Sendable {
    let name: String
    let history: [Double]
}

/// One request per symbol at a time; what was fetched is kept.
actor QuoteService {
    private let base: URL
    private var kept: [String: Details] = [:]
    private var running: [String: Task<Details, Error>] = [:]

    init(base: URL) { self.base = base }

    func quotes() async throws -> [Quote] { try await get("quotes") }

    func details(of symbol: String) async throws -> Details {
        if let known = kept[symbol] { return known }
        if let task = running[symbol] { return try await task.value }
        let task = Task { () throws -> Details in try await get("details/\(symbol)") }
        running[symbol] = task
        defer { running[symbol] = nil }
        let value = try await task.value
        kept[symbol] = value
        return value
    }

    /// All at once, in whatever order they come.
    func allDetails(of symbols: [String]) async -> [String: Details] {
        await withTaskGroup(of: (String, Details?).self) { group in
            for s in symbols { group.addTask { (s, try? await self.details(of: s)) } }
            var all: [String: Details] = [:]
            for await (s, d) in group { all[s] = d }
            return all
        }
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let (data, response) = try await URLSession.shared.data(from: base.appendingPathComponent(path))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

@MainActor
final class QuotesModel: ObservableObject {
    enum Phase { case waiting, loading, loaded, failed(String) }
    @Published private(set) var phase = Phase.waiting
    @Published private(set) var shown: [Quote] = []
    @Published private(set) var names: [String: Details] = [:]
    @Published private(set) var ticks = 0
    @Published var search = ""
    @Published private var all: [Quote] = []
    private var service: QuoteService?

    init() {
        Publishers.CombineLatest($all, $search.debounce(for: .milliseconds(150), scheduler: DispatchQueue.main).prepend(""))
            .map { quotes, text in text.isEmpty ? quotes : quotes.filter { $0.symbol.hasPrefix(text.uppercased()) } }
            .receive(on: RunLoop.main)
            .assign(to: &$shown)
    }

    func open(_ server: URL) {
        service = QuoteService(base: server)
        Task { await load() }
    }

    func load() async {
        guard let service else { return }
        phase = .loading
        do {
            all = try await service.quotes().sorted { $0.symbol < $1.symbol }
            names = await service.allDetails(of: all.map(\.symbol))
            phase = .loaded
        } catch {
            phase = .failed((error as? URLError)?.code == .badServerResponse ? "The server failed" : error.localizedDescription)
        }
    }

    /// Runs as long as the view that awaits it is there.
    func countTicks() async {
        let stream = AsyncStream<Void> { k in
            let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in k.yield() }
            k.onTermination = { _ in DispatchQueue.main.async { timer.invalidate() } }
        }
        for await _ in stream { ticks += 1 }
    }
}

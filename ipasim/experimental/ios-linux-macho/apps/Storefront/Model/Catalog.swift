import Foundation
import Observation

struct Product: Codable, Identifiable, Hashable {
    enum Category: String, Codable, CaseIterable, Identifiable {
        case kitchen, home, desk
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    let id: String
    let name: String
    let category: Category
    let price: Decimal
    let stock: Int
    let details: [String]
    let rating: Double
    let image: String
    let addedAt: Date

    var imageURL: URL { Bundle.main.bundleURL.appending(path: image) }
}

@MainActor @Observable
final class Catalog {
    enum State { case loading, loaded([Product]), failed(String) }
    enum Order: String, CaseIterable, Identifiable {
        case newest = "Newest", cheapest = "Price", best = "Rating"
        var id: Self { self }
    }

    private(set) var state = State.loading
    var category: Product.Category?
    var order = Order.newest
    var query = ""
    var favorites: Set<Product.ID> = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? []) {
        didSet { UserDefaults.standard.set(favorites.sorted(), forKey: "favorites") }
    }

    var products: [Product] {
        if case .loaded(let all) = state { all } else { [] }
    }

    var shown: [Product] {
        products
            .filter { category == nil || $0.category == category }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted {
                switch order {
                case .newest: $0.addedAt > $1.addedAt
                case .cheapest: $0.price < $1.price
                case .best: ($0.rating, $1.name) > ($1.rating, $0.name)
                }
            }
    }

    func load() async {
        guard case .loading = state else { return }
        do {
            let url = Bundle.main.url(forResource: "products", withExtension: "json")!
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            decoder.dateDecodingStrategy = .iso8601
            state = .loaded(try decoder.decode([Product].self, from: data))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func isFavorite(_ product: Product) -> Bool { favorites.contains(product.id) }

    func toggleFavorite(_ product: Product) {
        if favorites.remove(product.id) == nil { favorites.insert(product.id) }
    }
}

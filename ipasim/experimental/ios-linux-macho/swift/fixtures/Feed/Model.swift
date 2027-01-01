import Foundation

struct Article: Codable, Hashable {
    struct Author: Codable, Hashable { let name: String }
    let id: Int
    let title: String
    let body: String
    let author: Author
    let published: Date
    var isLong: Bool { body.count > 120 }
}

struct Page: Codable {
    let articles: [Article]
    let next: Int?
}

enum FeedError: LocalizedError {
    case status(Int), offline

    var errorDescription: String? {
        switch self {
        case .status(let code): return "The server answered \(code)."
        case .offline: return "There is no connection."
        }
    }
}

protocol FeedLoading: AnyObject {
    func load(page: Int, completion: @escaping (Result<Page, Error>) -> Void)
}

/// The network, with completion handlers as apps had them before async/await.
final class FeedClient: FeedLoading {
    var base: URL
    private let session: URLSession
    private lazy var decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(base: URL, session: URLSession = .shared) {
        self.base = base
        self.session = session
    }

    func load(page: Int, completion: @escaping (Result<Page, Error>) -> Void) {
        var parts = URLComponents(url: base.appendingPathComponent("articles"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "page", value: String(page))]
        var request = URLRequest(url: parts.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let result = Result<Page, Error> {
                if let error { throw (error as? URLError)?.code == .cannotConnectToHost ? FeedError.offline : error }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { throw FeedError.status(status) }
                return try self.decoder.decode(Page.self, from: data ?? Data())
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}

/// What was read, kept in the user defaults.
struct ReadList {
    private let key = "read"
    private let defaults = UserDefaults.standard
    private(set) var ids: Set<Int>

    init() { ids = Set(defaults.array(forKey: key) as? [Int] ?? []) }

    mutating func insert(_ id: Int) {
        guard ids.insert(id).inserted else { return }
        defaults.set(ids.sorted(), forKey: key)
        NotificationCenter.default.post(name: .readListChanged, object: nil, userInfo: ["count": ids.count])
    }
}

extension Notification.Name {
    static let readListChanged = Notification.Name("ReadListChanged")
}

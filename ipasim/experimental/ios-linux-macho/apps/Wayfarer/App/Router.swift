import Combine
import Foundation

/// wayfarer://places/3, wayfarer://places?q=lake, wayfarer://journal, wayfarer://settings
final class Router: ObservableObject {
    enum Tab: String { case places, journal, settings }

    @Published var tab = Tab.places
    @Published var path: [Place.ID] = []
    @Published var unknownLink: URL?
    let searches = PassthroughSubject<String, Never>()

    func open(_ url: URL) {
        guard url.scheme == "wayfarer", let tab = url.host().flatMap(Tab.init) else {
            unknownLink = url
            return
        }
        self.tab = tab
        guard tab == .places else { return }
        let parts = url.pathComponents.dropFirst()
        path = parts.compactMap(Int.init)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        if let query { searches.send(query) }
    }
}

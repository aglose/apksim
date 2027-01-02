import UIKit

// UIKit in Swift without a storyboard: scenes, a table with a diffable data source, search, an alert, URLSession and Codable.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let list = ListController(client: FeedClient(base: URL(string: "http://127.0.0.1:9")!))

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: scene)
        window?.rootViewController = UINavigationController(rootViewController: list)
        window?.makeKeyAndVisible()
        self.scene(scene, openURLContexts: connectionOptions.urlContexts)
    }

    /// feedfixture://open?server=http://127.0.0.1:8080
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let server = parts.queryItems?.first(where: { $0.name == "server" })?.value.flatMap(URL.init(string:)) else { return }
        list.open(server: server)
    }
}

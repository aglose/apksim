import UIKit

// The smallest app in Swift that does something: a label, and a button that counts.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = CounterController()
        window?.makeKeyAndVisible()
        return true
    }
}

final class CounterController: UIViewController {
    private let label = UILabel()
    private let button = UIButton(type: .system)
    private var taps = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        label.text = "Hello from Swift"
        label.textAlignment = .center
        label.frame = CGRect(x: 0, y: 200, width: view.bounds.width, height: 40)
        label.autoresizingMask = .flexibleWidth
        button.setTitle("Tap me", for: .normal)
        button.frame = CGRect(x: 0, y: 260, width: view.bounds.width, height: 44)
        button.autoresizingMask = .flexibleWidth
        button.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
        view.addSubview(label)
        view.addSubview(button)
    }

    @objc private func tapped(_ sender: UIButton) {
        taps += 1
        label.text = taps == 1 ? "Tapped once" : "Tapped \(taps) times"
    }
}

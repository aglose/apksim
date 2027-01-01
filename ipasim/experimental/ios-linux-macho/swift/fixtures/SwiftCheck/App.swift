import UIKit

/// Shows a line for each group of Checks.swift: "Strings: 22 ok", or what is wrong.
final class ResultsController: UIViewController {
    private let stack = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
        ])
        Task { await run() }
    }

    private func add(_ text: String) {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        stack.addArrangedSubview(label)
        print(text)
    }

    private func run() async {
        var failed = 0
        for group in groups {
            let checker = Checker()
            do { try await group.run(checker) } catch { checker.expect(false, "threw \(error)") }
            failed += checker.failures.count
            if checker.failures.isEmpty {
                add("\(group.name): \(checker.count) ok")
            } else {
                checker.failures.forEach { add("\(group.name) FAILED: \($0)") }
            }
        }
        add(failed == 0 ? "All checks passed" : "\(failed) checks failed")
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ResultsController()
        window?.makeKeyAndVisible()
        return true
    }
}

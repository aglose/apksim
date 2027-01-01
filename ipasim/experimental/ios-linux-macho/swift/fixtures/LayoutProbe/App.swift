import UIKit

/// Runs all steps three times over: the sizes, the values, the references. The lines go to standard output and to Documents/layouts.txt.
/// It uses UIKit alone on purpose: SwiftUI has nothing to do here but to be linked.
@MainActor func probe() {
    for phase in [Phase.sizes, .values, .copies] {
        Progress.phase = phase
        wrappers(); structure(); containers(); leaves(); styles(); drawing(); modifiers(); small(); gestures(); scenes()
        combineTypes(); foundationTypes(); graphicsTypes(); uikitTypes()
        if #available(iOS 16.0, *) { types16(); foundationTypes16(); chartTypes() }
        if #available(iOS 16.4, *) { types16_4() }
        if #available(iOS 17.0, *) { types17(); foundationTypes17() }
        #if compiler(>=6.0)
        if #available(iOS 18.0, *) { types18() }
        #endif
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { types26() }
        #endif
        wrapperValues(); structureValues(); containerValues(); leafValues(); drawingValues(); shapeValues(); modifierValues(); environmentValues()
        effectValues(); smallValues(); gestureValues(); frameworkValues()
        if #available(iOS 16.0, *) { values16(); chartValues() }
        if #available(iOS 17.0, *) { values17() }
    }
}

final class ProbeController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        let label = UILabel(frame: CGRect(x: 16, y: 80, width: 340, height: 100))
        label.numberOfLines = 0
        label.text = "LayoutProbe"
        view.addSubview(label)
        perform(#selector(run), with: label, afterDelay: 0)
    }

    @objc private func run(_ label: UILabel) {
        Progress.start()
        probe()
        Progress.finish()
        label.text = "LayoutProbe done: \(Progress.steps) steps in this start"
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ProbeController()
        window?.makeKeyAndVisible()
        return true
    }
}

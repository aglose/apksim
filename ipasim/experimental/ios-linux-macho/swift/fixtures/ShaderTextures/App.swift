import Metal
import UIKit

// The shaders are what this app is for: they show what Xcode makes of each part of the language. The app says which of them the device takes.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let label = UILabel()
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = result()
        let page = UIViewController()
        page.view = label
        label.backgroundColor = .white
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = page
        window?.makeKeyAndVisible()
        return true
    }
    func result() -> String {
        guard let device = MTLCreateSystemDefaultDevice() else { return "no device" }
        guard let library = device.makeDefaultLibrary() else { return "no library" }
        var refused: [String] = []
        for name in library.functionNames.sorted() {
            guard let function = library.makeFunction(name: name) else { refused.append(name); continue }
            if function.functionType == .kernel, (try? device.makeComputePipelineState(function: function)) == nil { refused.append(name) }
        }
        for name in refused { print("refused: \(name)") }
        return "\(library.functionNames.count) functions, \(refused.count) refused"
    }
}

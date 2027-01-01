// The tabs of an iPad: the bar at the top, and the sidebar that it turns into. First with UIKit (Kit.swift), then with SwiftUI (Views.swift).
// checktabs://Kit and checktabs://Views open them; the paths of the links ask for changes.
import Accessibility
import SwiftUI
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    window = UIWindow(frame: UIScreen.main.bounds)
    window!.rootViewController = UIHostingController(rootView: Text("page none"))
    window!.makeKeyAndVisible()
    return true
  }
  func application(_ a: UIApplication, open url: URL, options o: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    guard #available(iOS 18, *) else { return false }
    let what = String(url.path.dropFirst())
    if !what.isEmpty {
      if let k = window?.rootViewController as? Kit { k.does(what) } else if let s = window?.rootViewController as? Six { s.does(what) } else { Shop.shared.does(what) }
      return true
    }
    switch url.host {
    case "Kit": window!.rootViewController = Kit()
    case "Old": window!.rootViewController = old()
    case "Six": window!.rootViewController = Six()
    case "Some": window!.rootViewController = UIHostingController(rootView: Some_())
    case "Views":
      AccessibilityNotification.ScreenChanged().post()  // nobody listens: it is here for the name that Xcode gives it
      window!.rootViewController = UIHostingController(rootView: Views(isAdaptable: true))
    case "Plain": window!.rootViewController = UIHostingController(rootView: Views(isAdaptable: false))
    default: window!.rootViewController = UIHostingController(rootView: Text("page none"))
    }
    return true
  }
}

final class Page: UIViewController {
  let name: String
  init(_ n: String) { name = n; super.init(nibName: nil, bundle: nil); title = n }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidLoad() {
    view.backgroundColor = .systemBackground
    let l = UILabel()
    l.text = "This is \(name)"; l.accessibilityIdentifier = "at"
    l.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(l)
    NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20), l.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)])
    print("made \(name)")
  }
}
/// Tabs as an app from before iOS 18 has them: an iPad shows them at the top too.
@MainActor func old() -> UITabBarController {
  let t = UITabBarController()
  t.viewControllers = ["One", "Two", "Three"].enumerated().map { i, n in
    let p = Page(n), c = i == 1 ? UINavigationController(rootViewController: p) : p
    c.tabBarItem = UITabBarItem(title: n, image: UIImage(systemName: "star"), tag: i)
    if i == 1 { p.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .add) }
    return c
  }
  return t
}
/// More tabs than a bar at the bottom has room for, one of them with two columns of its own; the size class is the app's to say.
@available(iOS 18, *)
final class Six: UIViewController {
  let tabs = UITabBarController()
  override func viewDidLoad() {
    tabs.viewControllers = ["One", "Two", "Three", "Four", "Five", "Six"].enumerated().map { i, n in
      let p = Page(n), c: UIViewController
      if n == "Five" {
        let s = UISplitViewController(style: .doubleColumn)
        s.setViewController(Page("Left"), for: .primary); s.setViewController(p, for: .secondary)
        s.preferredDisplayMode = .oneBesideSecondary
        c = s
      } else { c = p }
      c.tabBarItem = UITabBarItem(title: n, image: UIImage(systemName: "star"), tag: i)
      return c
    }
    addChild(tabs); tabs.view.frame = view.bounds; tabs.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(tabs.view); tabs.didMove(toParent: self)
  }
  func does(_ what: String) {
    switch what {
    case "narrow": tabs.traitOverrides.horizontalSizeClass = .compact
    case "wide": tabs.traitOverrides.horizontalSizeClass = .regular
    default: print("tabs: at \(tabs.selectedIndex) of \(tabs.viewControllers?.count ?? 0) more \(tabs.moreNavigationController.viewControllers.count)")
    }
  }
}

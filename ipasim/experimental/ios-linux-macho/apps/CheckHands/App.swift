// What a finger takes hold of in UIKit: pages that grow out of a view and are dragged back into it, tab bars that become small, cards, the groups of a
// navigation bar, menus that load their contents, and symbols whose layers light up. A page is opened by its name in a URL: checkhands://Zoom.
import SwiftUI
import UIKit

@main
final class Delegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    window = UIWindow(frame: UIScreen.main.bounds)
    window!.rootViewController = Page("page none")
    window!.makeKeyAndVisible()
    return true
  }
  func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    let old = window!.rootViewController
    old?.dismiss(animated: false)
    switch url.host {
    case "Zoom": window!.rootViewController = UINavigationController(rootViewController: Zoomed())
    case "Small": window!.rootViewController = small()
    case "Groups": window!.rootViewController = UINavigationController(rootViewController: Groups())
    case "Menus": window!.rootViewController = Menus()
    case "Lights": window!.rootViewController = Lights()
    default: window!.rootViewController = Page("page none")
    }
    return true
  }
}

func label(_ text: String, _ frame: CGRect) -> UILabel {
  let l = UILabel(frame: frame)
  l.text = text
  return l
}
func button(_ title: String, _ y: CGFloat, _ action: @escaping () -> Void) -> UIButton {
  let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in action() })
  b.frame = CGRect(x: 20, y: y, width: 200, height: 44)
  return b
}
class Page: UIViewController {
  let name: String
  init(_ n: String) { name = n; super.init(nibName: nil, bundle: nil) }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidLoad() {
    view.backgroundColor = .white
    view.addSubview(label(name, CGRect(x: 20, y: 300, width: 300, height: 30)))
  }
}

final class Zoomed: UIViewController, UIAdaptivePresentationControllerDelegate {
  let tile = UIView(frame: CGRect(x: 20, y: 600, width: 80, height: 80))
  var shown: UIViewController?
  override func viewDidLoad() {
    view.backgroundColor = .white
    tile.backgroundColor = .red
    view.addSubview(tile)
    let kinds: [(String, (Page) -> Void)] = [
      ("Push", { [weak self] p in self?.navigationController?.pushViewController(p, animated: true) }),
      ("Full", { [weak self] p in p.modalPresentationStyle = .fullScreen; self?.come(p) }),
      ("Sheet", { [weak self] p in self?.come(p) }),
      ("Halves", { [weak self] p in p.sheetPresentationController?.detents = [.medium(), .large()]; p.sheetPresentationController?.selectedDetentIdentifier = .large; self?.come(p) }),
      ("Held", { [weak self] p in p.isModalInPresentation = true; self?.come(p) }),
      ("Card", { [weak self] p in p.preferredTransition = nil; p.modalPresentationStyle = .formSheet; self?.come(p) }),
    ]
    for (i, k) in kinds.enumerated() {
      view.addSubview(button(k.0, 100 + CGFloat(i) * 50) { [weak self] in
        guard let self else { return }
        let p = Page("page " + k.0)
        p.preferredTransition = .zoom { [weak self] (_: UIViewController.Transition.ZoomSourceViewProviderContext) -> UIView? in self?.tile }
        shown = p
        k.1(p)
      })
    }
  }
  func come(_ p: Page) {
    p.presentationController?.delegate = self
    // What a page has lost since it came must not end the app when a finger goes over it.
    if p.name == "page Full" { p.loadViewIfNeeded(); p.view.addSubview(button("Forget", 400) { p.preferredTransition = nil; print("forgotten") }) }
    if p.name == "page Full" { p.view.addSubview(button("Leave", 450) { p.dismiss(animated: true) }) }
    present(p, animated: true)
  }
  func presentationControllerDidAttemptToDismiss(_ c: UIPresentationController) { print("tried") }
  func presentationControllerWillDismiss(_ c: UIPresentationController) { print("will go") }
  func presentationControllerDidDismiss(_ c: UIPresentationController) { print("went") }
}

final class Rows: UITableViewController {
  override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { 40 }
  override func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
    let c = UITableViewCell()
    c.textLabel?.text = "Row \(p.row)"
    return c
  }
}
final class Bar: UITabBarController {
  var was: CGFloat = 0
  /// How often the bar changed its height.
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let h = tabBar.frame.height
    if h != was { print("bar \(Int(h))"); was = h }
  }
}
func small() -> UIViewController {
  let t = Bar(), a = Rows(), b = Page("second")
  a.tabBarItem = UITabBarItem(title: "List", image: UIImage(systemName: "list.bullet"), tag: 0)
  b.tabBarItem = UITabBarItem(title: "Other", image: UIImage(systemName: "star"), tag: 1)
  t.viewControllers = [a, b]
  t.tabBarMinimizeBehavior = .onScrollDown
  t.bottomAccessory = UITabAccessory(contentView: label("playing", CGRect(x: 0, y: 0, width: 200, height: 40)))
  return t
}

final class Groups: UIViewController {
  var layouts = 0
  func item(_ t: String) -> UIBarButtonItem { UIBarButtonItem(primaryAction: UIAction(title: t) { _ in print("did \(t)") }) }
  override func viewDidLoad() {
    view.backgroundColor = .white
    let n = navigationItem
    n.pinnedTrailingGroup = nil
    n.pinnedTrailingGroup = .fixedGroup(items: [item("Old")])
    n.pinnedTrailingGroup = .fixedGroup(items: [item("Pin")])
    n.centerItemGroups = [.fixedGroup(items: [item("Mid")])]
    n.additionalOverflowItems = UIDeferredMenuElement.uncached { done in done([UIAction(title: "Extra") { _ in print("did Extra") }]) }
    view.addSubview(button("Unpin", 400) { n.pinnedTrailingGroup = nil })
    // A filter of an unknown kind is no reason to stop.
    let odd = UIView(frame: CGRect(x: 20, y: 500, width: 40, height: 40)), in2 = UIView(frame: CGRect(x: 10, y: 10, width: 40, height: 40))
    odd.backgroundColor = .green; in2.backgroundColor = .blue
    in2.layer.compositingFilter = "multiplyBlendMode"
    in2.layer.opacity = 0.5
    odd.addSubview(in2); view.addSubview(odd)
  }
  override func viewDidLayoutSubviews() { layouts += 1; print("layout \(layouts)") }
}

final class Menus: UIViewController {
  var asked = 0
  override func viewDidLoad() {
    view.backgroundColor = .white
    let b = UIButton(type: .system)
    b.setTitle("Low", for: .normal)
    // At the lower edge: the menu goes up from there.
    b.frame = CGRect(x: 20, y: view.bounds.height - 120, width: 200, height: 44)
    b.showsMenuAsPrimaryAction = true
    b.menu = UIMenu(children: [
      UIAction(title: "First") { _ in },
      UIDeferredMenuElement.uncached { [weak self] done in
        self!.asked += 1
        print("asked \(self!.asked)")
        done([UIAction(title: "Now") { _ in }])
      },
      UIDeferredMenuElement.uncached { done in
        print("asked late")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done([UIAction(title: "Late") { _ in }]) }
      },
    ])
    view.addSubview(b)
  }
}

final class Lights: UIViewController {
  let icon = UIImageView(image: UIImage(systemName: "wifi")), says = label("", CGRect(x: 20, y: 300, width: 300, height: 30))
  let host = UIHostingController(rootView: AnyView(Image(systemName: "wifi").symbolEffect(.variableColor)))
  func images(_ v: UIView) -> [UIImageView] { (v as? UIImageView).map { [$0] } ?? v.subviews.flatMap(images) }
  override func viewDidLoad() {
    view.backgroundColor = .white
    icon.frame = CGRect(x: 20, y: 100, width: 60, height: 60)
    for v in [icon, says] as [UIView] { view.addSubview(v) }
    addChild(host); host.view.frame = CGRect(x: 100, y: 100, width: 60, height: 60); view.addSubview(host.view); host.didMove(toParent: self)
    icon.addSymbolEffect(.pulse)
    icon.addSymbolEffect(.variableColor)
    view.addSubview(button("Pulse", 350) { [icon] in icon.removeSymbolEffect(ofType: .pulse) })
    view.addSubview(button("Change", 400) { [icon] in icon.image = UIImage(systemName: "speaker.wave.3") })
    view.addSubview(button("Away", 450) { [icon, unowned self] in icon.removeFromSuperview(); view.addSubview(icon) })
    view.addSubview(button("Stop", 500) { [icon] in icon.removeSymbolEffect(ofType: .variableColor) })
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] t in
      guard let self else { return t.invalidate() }
      let one = images(host.view).first, frames = icon.animationImages ?? []
      says.text = "lights \(icon.isAnimating) \(frames.isEmpty ? "none" : frames.first!.size == icon.image!.size ? "own" : "other") view \(one?.isAnimating == true)"
    }
  }
}

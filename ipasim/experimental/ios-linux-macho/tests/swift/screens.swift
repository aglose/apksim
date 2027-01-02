// An app of ordinary screens as its files have them: associated objects, layouts, pages, tabs, search, drawing, text, downloads, archives.
import Foundation
import ObjectiveC
import UIKit

private var key: UInt8 = 0
extension UIView {
  @objc dynamic var badge: String? {
    get { objc_getAssociatedObject(self, &key) as? String }
    set { objc_setAssociatedObject(self, &key, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
  }
  static func swizzle() {
    guard let a = class_getInstanceMethod(self, #selector(layoutSubviews)), let b = class_getInstanceMethod(self, #selector(getter: badge))
    else { return }
    method_exchangeImplementations(a, b)
  }
  @IBInspectable var radius: CGFloat {
    get { layer.cornerRadius }
    set { layer.cornerRadius = newValue }
  }
  static func fromNib<T: UIView>(_ type: T.Type) -> T {
    Bundle(for: type).loadNibNamed(String(describing: type), owner: nil, options: nil)?.first as! T
  }
}

final class LeftAligned: UICollectionViewFlowLayout {
  override func prepare() {
    super.prepare()
    minimumLineSpacing = 4
    sectionInset = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
    estimatedItemSize = UICollectionViewFlowLayout.automaticSize
  }
  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
    let all = super.layoutAttributesForElements(in: rect)?.map { $0.copy() as! UICollectionViewLayoutAttributes }
    all?.filter { $0.representedElementCategory == .cell }.forEach { $0.frame.origin.x = 0 }
    return all
  }
  override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }
  override func targetContentOffset(forProposedContentOffset p: CGPoint, withScrollingVelocity velocity: CGPoint) -> CGPoint { p }
}

final class Pages: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
  init() { super.init(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 10]) }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func viewDidLoad() {
    super.viewDidLoad()
    dataSource = self
    delegate = self
    setViewControllers([UIViewController()], direction: .forward, animated: false, completion: nil)
  }
  func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController)
    -> UIViewController?
  { nil }
  func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController)
    -> UIViewController?
  { nil }
  func pageViewController(
    _ p: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
    transitionCompleted completed: Bool
  ) {}
}

final class Tabs: UITabBarController, UITabBarControllerDelegate, UISplitViewControllerDelegate {
  override func viewDidLoad() {
    super.viewDidLoad()
    delegate = self
    let split = UISplitViewController(style: .doubleColumn)
    split.preferredDisplayMode = .oneBesideSecondary
    split.setViewController(UIViewController(), for: .primary)
    split.delegate = self
    let home = UINavigationController(rootViewController: UIViewController())
    home.tabBarItem = UITabBarItem(title: "Home", image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
    home.tabBarItem.badgeValue = "1"
    viewControllers = [home, split]
    let look = UITabBarAppearance()
    look.configureWithOpaqueBackground()
    look.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor.red]
    tabBar.standardAppearance = look
    if #available(iOS 15.0, *) { tabBar.scrollEdgeAppearance = look }
    let nav = UINavigationBarAppearance()
    nav.titleTextAttributes = [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
    UINavigationBar.appearance().standardAppearance = nav
    UINavigationBar.appearance(whenContainedInInstancesOf: [UINavigationController.self]).tintColor = .systemBlue
  }
  func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool { true }
  func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn c: UISplitViewController.Column)
    -> UISplitViewController.Column
  { .primary }
  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { [.portrait, .landscapeLeft] }
  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {}
  }
  override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate(alongsideTransition: { _ in }, completion: { context in print(context.isCancelled) })
  }
}

final class Search: UITableViewController, UISearchResultsUpdating, UISearchBarDelegate, UITableViewDataSourcePrefetching {
  let search = UISearchController(searchResultsController: nil)
  override func viewDidLoad() {
    super.viewDidLoad()
    search.searchResultsUpdater = self
    search.obscuresBackgroundDuringPresentation = false
    search.searchBar.placeholder = "Search"
    search.searchBar.scopeButtonTitles = ["a"]
    search.searchBar.searchTextField.backgroundColor = .white
    navigationItem.searchController = search
    definesPresentationContext = true
    tableView.keyboardDismissMode = .onDrag
    tableView.prefetchDataSource = self
    refreshControl = UIRefreshControl()
    refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
  }
  @objc private func reload() { refreshControl?.endRefreshing() }
  func updateSearchResults(for searchController: UISearchController) { _ = searchController.searchBar.text }
  func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {}
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }
  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "a")
    cell.accessoryType = .disclosureIndicator
    cell.selectionStyle = .none
    cell.detailTextLabel?.text = "b"
    return cell
  }
  override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt i: IndexPath) -> UISwipeActionsConfiguration? {
    let delete = UIContextualAction(style: .destructive, title: "Delete") { action, view, done in done(true) }
    delete.image = UIImage(systemName: "trash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold, scale: .large))
    let c = UISwipeActionsConfiguration(actions: [delete])
    c.performsFirstActionWithFullSwipe = false
    return c
  }
  override func tableView(_ t: UITableView, contextMenuConfigurationForRowAt i: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
    UIContextMenuConfiguration(identifier: i as NSIndexPath, previewProvider: nil) { _ in
      UIMenu(title: "", children: [UIAction(title: "Copy", image: UIImage(systemName: "doc"), attributes: [.destructive]) { _ in }])
    }
  }
  override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
    if segue.identifier == "x", let to = segue.destination as? Tabs { to.selectedIndex = 1 }
    let story = UIStoryboard(name: "Main", bundle: nil)
    _ = story.instantiateViewController(withIdentifier: "a") as? Tabs
    _ = story.instantiateInitialViewController()
  }
}

@IBDesignable final class Gauge: UIView {
  @IBOutlet private weak var label: UILabel!
  override class var layerClass: AnyClass { CAShapeLayer.self }
  override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 20) }
  override func draw(_ rect: CGRect) {
    guard let c = UIGraphicsGetCurrentContext() else { return }
    c.saveGState()
    defer { c.restoreGState() }
    c.setFillColor(UIColor.red.cgColor)
    c.setLineWidth(2)
    c.setLineCap(.round)
    c.setBlendMode(.multiply)
    c.setShadow(offset: .zero, blur: 2, color: UIColor.black.cgColor)
    c.move(to: .zero)
    c.addLine(to: CGPoint(x: 1, y: 1))
    c.addArc(center: .zero, radius: 3, startAngle: 0, endAngle: .pi, clockwise: true)
    c.strokePath()
    c.fill(rect)
    let space = CGColorSpaceCreateDeviceRGB()
    if let g = CGGradient(colorsSpace: space, colors: [UIColor.red.cgColor] as CFArray, locations: [0]) {
      c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 1), options: [.drawsAfterEndLocation])
    }
    ("a" as NSString).draw(at: .zero, withAttributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
    let image = UIGraphicsImageRenderer(size: rect.size).image { context in
      UIColor.blue.setFill(); context.fill(rect); context.cgContext.fillEllipse(in: rect)
    }
    image.draw(in: rect, blendMode: .normal, alpha: 0.5)
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event); _ = touches.first?.location(in: self)
  }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { bounds.insetBy(dx: -10, dy: -10).contains(point) ? self : nil }
  override func didMoveToSuperview() { super.didMoveToSuperview(); setContentHuggingPriority(.required, for: .vertical) }
  override func accessibilityActivate() -> Bool { true }
}

func text() -> NSAttributedString {
  let p = NSMutableParagraphStyle()
  p.lineSpacing = 2
  p.alignment = .center
  p.lineBreakMode = .byTruncatingTail
  let s = NSMutableAttributedString(
    string: "abc", attributes: [.paragraphStyle: p, .kern: 1.5, .underlineStyle: NSUnderlineStyle.single.rawValue, .baselineOffset: 1])
  s.addAttribute(.link, value: URL(string: "a")!, range: NSRange(location: 0, length: 1))
  s.addAttributes([.strikethroughStyle: NSUnderlineStyle.thick.rawValue], range: (s.string as NSString).range(of: "b"))
  s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length), options: [.longestEffectiveRangeNotRequired]) {
    value, range, stop in stop.pointee = true
  }
  let a = NSTextAttachment()
  a.image = UIImage(systemName: "a")
  a.bounds = CGRect(x: 0, y: -2, width: 10, height: 10)
  s.append(NSAttributedString(attachment: a))
  _ =
    s.boundingRect(
      with: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
    ).integral
  let storage = NSTextStorage(attributedString: s), manager = NSLayoutManager(), box = NSTextContainer(size: .zero)
  storage.addLayoutManager(manager)
  manager.addTextContainer(box)
  _ = manager.glyphRange(for: box)
  _ = manager.characterIndex(for: .zero, in: box, fractionOfDistanceBetweenInsertionPoints: nil)
  _ = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .boldSystemFont(ofSize: 12))
  _ = UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withSymbolicTraits(.traitBold)!, size: 0)
  return s
}

final class Fetch: Operation, URLSessionDownloadDelegate, @unchecked Sendable {
  override var isAsynchronous: Bool { true }
  private var done = false {
    willSet { willChangeValue(forKey: "isFinished") }
    didSet { didChangeValue(forKey: "isFinished") }
  }
  override var isFinished: Bool { done }
  lazy var session = URLSession(configuration: .background(withIdentifier: "a"), delegate: self, delegateQueue: .main)
  override func start() {
    var r = URLRequest(url: URL(string: "https://example.com")!)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = try? JSONSerialization.data(withJSONObject: ["a": 1], options: [.prettyPrinted, .sortedKeys])
    session.downloadTask(with: r).resume()
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    let to = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("a")
    do { try FileManager.default.moveItem(at: location, to: to) } catch CocoaError.fileWriteFileExists {} catch let e as NSError
      where e.domain == NSCocoaErrorDomain
    { print(e.code) } catch {}
  }
  func urlSession(
    _ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData b: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    print(
      Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), downloadTask.taskIdentifier, downloadTask.originalRequest?.url as Any)
  }
  func urlSession(
    _ s: URLSession, didReceive c: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = c.protectionSpace.serverTrust else {
      return completionHandler(.performDefaultHandling, nil)
    }
    completionHandler(.useCredential, URLCredential(trust: trust))
  }
}

final class Item: NSObject, NSSecureCoding {
  static var supportsSecureCoding: Bool { true }
  let name: String
  init(name: String) { self.name = name }
  required init?(coder: NSCoder) {
    guard let n = coder.decodeObject(of: NSString.self, forKey: "n") else { return nil }; name = n as String
  }
  func encode(with coder: NSCoder) { coder.encode(name, forKey: "n") }
}

func archives() throws {
  let data = try NSKeyedArchiver.archivedData(withRootObject: Item(name: "a"), requiringSecureCoding: true)
  _ = try NSKeyedUnarchiver.unarchivedObject(ofClass: Item.self, from: data)
  _ = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, Item.self], from: data) as? [Item]
  let p = NSPredicate(format: "name BEGINSWITH[c] %@ AND age > %d", "a", 3)
  _ = ([Item(name: "a")] as NSArray).filtered(using: p)
  _ = NSCompoundPredicate(andPredicateWithSubpredicates: [p, NSPredicate(value: true)])
  let r = try NSRegularExpression(pattern: "a(b)", options: .caseInsensitive)
  r.enumerateMatches(in: "ab", range: NSRange("ab".startIndex..., in: "ab")) { match, flags, stop in _ = match?.range(at: 1) }
  let d = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
  _ = d.firstMatch(in: "a", options: [], range: NSMakeRange(0, 1))?.url
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateStyle = .medium
  f.timeZone = TimeZone(secondsFromGMT: 0)
  _ = f.date(from: "x").map(f.string(from:))
  let n = NumberFormatter()
  n.numberStyle = .currency
  n.maximumFractionDigits = 2
  _ = n.string(from: 3) ?? n.string(from: NSNumber(value: 1.5))
  _ = ByteCountFormatter.string(fromByteCount: 3, countStyle: .file)
  _ = ISO8601DateFormatter().date(from: "a")
  _ = Calendar.current.dateComponents([.year, .day], from: Date(), to: Date()).day
  _ = RelativeDateTimeFormatter().localizedString(for: Date(), relativeTo: Date())
  let length = Measurement(value: 1, unit: UnitLength.kilometers)
  _ = MeasurementFormatter().string(from: length)
  _ = UserDefaults(suiteName: "group.a")?.array(forKey: "x") as? [String]
  UserDefaults.standard.register(defaults: ["a": true])
  Thread.sleep(forTimeInterval: 0)
  RunLoop.current.run(mode: .default, before: Date.distantFuture)
  _ = NSUserActivity(activityType: "a").webpageURL
  _ = NSClassFromString("A") as? UIViewController.Type
  NSLog("%@ %d", "a", 1)
  let exact = NSDecimalNumber(string: "1.1").adding(.one).rounding(accordingToBehavior: nil)
  _ = exact.compare(0) == .orderedAscending
}

@main final class App: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ application: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = Tabs()
    window?.makeKeyAndVisible()
    application.registerForRemoteNotifications()
    application.shortcutItems = [
      UIApplicationShortcutItem(type: "a", localizedTitle: "b", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(type: .add))
    ]
    return o?[.url] == nil
  }
  func application(_ a: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    options[.sourceApplication] != nil
  }
  func application(_ a: UIApplication, continue u: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void)
    -> Bool
  { u.activityType == NSUserActivityTypeBrowsingWeb }
  func application(
    _ a: UIApplication, didReceiveRemoteNotification i: [AnyHashable: Any],
    fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void
  ) { done(.newData) }
  func application(_ a: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken t: Data) {}
  func application(_ a: UIApplication, handleEventsForBackgroundURLSession i: String, completionHandler: @escaping () -> Void) {}
  func applicationDidEnterBackground(_ application: UIApplication) {
    var id = UIBackgroundTaskIdentifier.invalid
    id = application.beginBackgroundTask(withName: "a") { application.endBackgroundTask(id) }
  }
}

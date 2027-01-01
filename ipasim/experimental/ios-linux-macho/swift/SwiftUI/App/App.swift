// App: how one starts. The delegate of UIKit is ours, and hands on to the app's own (`UIApplicationDelegateAdaptor`) what it answers to.
#if canImport(UIKit)
import CoreGraphics
import Combine
import Foundation
import Observation
import QuartzCore
import UIKit

@MainActor @preconcurrency public protocol App {
  associatedtype Body: Scene
  @SceneBuilder var body: Body { get }
  init()
}
extension App {
  public static func main() {
    _ApxAppRunner.shared = _ApxAppTree(Self())
    exit(UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(_ApxAppDelegate.self)))
  }
}

/// The running app without its type.
class _ApxAppRunner {
  nonisolated(unsafe) static var shared: _ApxAppRunner!
  /// The scene of a `UIHostingSceneDelegate` (Bridge/HostingScene.swift), beside the app's own or in an app that UIKit runs.
  nonisolated(unsafe) static var hosted: _ApxAppRunner?
  static var all: [_ApxAppRunner] { [shared, hosted].compactMap { $0 } }
  /// `scenePhase` and what else a scene gives to its views.
  var environment = EnvironmentValues()
  private let current = _ApxScenePhase(.background)
  var phase: ScenePhase { get { current.now } set { if newValue != current.now { current.now = newValue } } }
  var hasBeenActive = false
  init() { environment.phase = current; environment.enter(observed: _ApxAppDelegate.own) }
  private(set) var controllers: [_ApxWindowController] = []
  /// The window group that a new window shows.
  var windows: [_ApxWindowPart] { scenes.map(_apxWindows) ?? [] }
  /// All that the body made.
  var scenes: _ApxPartNode? { nil }
  /// Hears of the app's phase from now on.
  static func watch() { _ = watching }
  private static let watching: Void = {
    let c = NotificationCenter.default
    func on(_ n: Notification.Name, _ p: ScenePhase) { c.addObserver(forName: n, object: nil, queue: nil) { _ in
      let all = _ApxAppRunner.all
      for a in all { a.phase = p; a.hasBeenActive = a.hasBeenActive || p == .active }
      if p == .inactive && all.contains(where: \.hasBeenActive) { CATransaction.flush() }   // the next one follows at once: without a turn between them nobody would see this one
    } }
    on(UIApplication.didBecomeActiveNotification, .active)
    on(UIApplication.willResignActiveNotification, .inactive)
    on(UIApplication.willEnterForegroundNotification, .inactive)
    on(UIApplication.didEnterBackgroundNotification, .background)
  }()

  /// `d`: the app's delegate of the window's scene.
  func show(in window: UIWindow, _ d: AnyObject? = nil) {
    guard let part = windows.first else { _apxGap("an app without a WindowGroup"); return }
    let c = _ApxWindowController(rootView: part.content(), part.context.environment, d)
    controllers.append(c)
    window.rootViewController = c
    window.makeKeyAndVisible()
  }
  func contentChanged() { if let part = windows.first { for c in controllers { c.show(part.content(), part.context.environment) } } }
  static func open(_ url: URL) { for a in all { a.open(url) } }
  static func `continue`(_ a: NSUserActivity) { for r in all { r.continue(a) } }
  func open(_ url: URL) { for c in controllers { c.host?.visit { ($0 as? _ApxEventNode)?.open?(url) } } }
  func `continue`(_ a: NSUserActivity) { for c in controllers { c.host?.visit { if let n = $0 as? _ApxEventNode, n.activity == a.activityType { n.go?(a) } } } }
}
/// The content of a window. Not a UIHostingController<AnyView> of another kind: an app that looks for one finds it.
final class _ApxWindowController: UIHostingController<AnyView> {
  /// As documented, a delegate that is an observable object is in the environment: the app's in all windows, a scene's in its own.
  private var delegate: AnyObject?, from: _ApxEnvironmentEntry?
  convenience init(rootView: AnyView, _ e: EnvironmentValues, _ d: AnyObject?) { self.init(rootView: rootView); delegate = d; take(e) }
  private func take(_ e: EnvironmentValues) {
    if let from, from === e.head { return }                    // the same object while nothing in it changed
    from = e.head
    var e = e
    e.enter(observed: delegate); given = e
  }
  func show(_ v: AnyView, _ e: EnvironmentValues) { take(e); rootView = v }
}
extension EnvironmentValues {
  mutating func enter(observed d: AnyObject?) {
    func one<T: ObservableObject>(_ o: T) { self[object: _ApxObjectKey<T>()] = o }
    func two<T: AnyObject & Observable>(_ o: T) { self[object: _ApxObjectKey<T>()] = o }
    if let o = d as? any ObservableObject { one(o) } else if let o = d as? any AnyObject & Observable { two(o) }
  }
}

/// Runs the app's body, and the scenes', when their state changes. They have nodes like a view's, in a host without a screen.
final class _ApxAppTree<A: App>: _ApxAppRunner {
  private let app: A, nowhere = UIView(), host: _ApxHost
  private var root: _ApxPartNode!, scene: _ApxPartNode?
  init(_ a: A) {
    app = a
    host = _ApxHost(nowhere, _ApxUIKit.shared, bounds: { .zero })
    super.init()
    root = _ApxPartNode(_ApxContext(environment: environment, host: host))
    root.changed = { [unowned self] in self.run() }
    host.updated = { [unowned self] in self.contentChanged() }   // after each turn: only state of the app or of a scene makes one
    run()
  }
  private func run() {
    var a = app
    root.context.environment = environment; root.slots.context.environment = environment
    scene = A.Body._apxPart(_apxTracking(root.slots) { _apxAttachProperties(of: &a, root.slots); return a.body }, scene, root.context)
  }
  override var scenes: _ApxPartNode? { scene }
}

// MARK: Delegates

@propertyWrapper public struct UIApplicationDelegateAdaptor<DelegateType: NSObject & UIApplicationDelegate>: DynamicProperty {
  public init(_ delegateType: DelegateType.Type = DelegateType.self) { if _ApxAppDelegate.own == nil { _ApxAppDelegate.own = delegateType.init() } }
  public var wrappedValue: DelegateType { _ApxAppDelegate.own as! DelegateType }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    func one<T: ObservableObject>(_ d: T) { _ApxObserver.attach(d, o, slot) }
    if let d = _ApxAppDelegate.own as? any ObservableObject { one(d) }
  }
}
extension UIApplicationDelegateAdaptor where DelegateType: ObservableObject {
  public init(_ delegateType: DelegateType.Type = DelegateType.self) { if _ApxAppDelegate.own == nil { _ApxAppDelegate.own = delegateType.init() } }
  public var projectedValue: ObservedObject<DelegateType>.Wrapper { ObservedObject.Wrapper(root: wrappedValue) }
}

final class _ApxAppDelegate: UIResponder, UIApplicationDelegate {
  /// The app's.
  nonisolated(unsafe) static var own: (NSObject & UIApplicationDelegate)?
  private var own: (NSObject & UIApplicationDelegate)? { _ApxAppDelegate.own }
  var window: UIWindow?

  // What this class does not have goes to the app's. UIKit asks by `responds(to:)`, and Foundation forwards.
  override func responds(to s: Selector!) -> Bool { super.responds(to: s) || own?.responds(to: s) == true }
  override func forwardingTarget(for s: Selector!) -> Any? { own?.responds(to: s) == true ? own : super.forwardingTarget(for: s) }

  func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    let opens = own?.application?(app, didFinishLaunchingWithOptions: o) ?? true
    _ApxAppRunner.watch()
    // An app without a scene manifest is started without scenes by this UIKit. UNDOCUMENTED: a phone gives it one all the same.
    if Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") == nil {
      let w = UIWindow(frame: UIScreen.main.bounds)
      window = w
      _ApxAppRunner.shared.show(in: w)
    }
    return opens
  }
  func application(_ app: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let c = own?.application?(app, configurationForConnecting: s, options: options) ?? UISceneConfiguration(name: nil, sessionRole: s.role)
    _ApxSceneDelegate.ownClass = c.delegateClass
    c.delegateClass = _ApxSceneDelegate.self
    return c
  }
  func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    let taken = own?.application?(app, open: url, options: options) ?? false
    _ApxAppRunner.open(url); return taken || true
  }
  func application(_ app: UIApplication, continue a: NSUserActivity, restorationHandler h: @escaping ([any UIUserActivityRestoring]?) -> Void) -> Bool {
    _ = own?.application?(app, continue: a, restorationHandler: h)
    _ApxAppRunner.continue(a); return true
  }
  /// UNDOCUMENTED: what happens when both a scene and the app's own delegate want it. The scene gets it here, as its handler is what calls the completion.
  func application(_ app: UIApplication, handleEventsForBackgroundURLSession name: String, completionHandler done: @escaping () -> Void) {
    if _ApxBackground.start(.urlsession, name, in: _ApxAppRunner.all.compactMap(\.scenes), done) { return }
    // Called through `responds`: an app's delegate that does not have it would leave the system waiting.
    if let own, own.responds(to: #selector(UIApplicationDelegate.application(_:handleEventsForBackgroundURLSession:completionHandler:))) {
      own.application?(app, handleEventsForBackgroundURLSession: name, completionHandler: done)
    } else { done() }
  }
}
final class _ApxSceneDelegate: UIResponder, UIWindowSceneDelegate {
  nonisolated(unsafe) static var ownClass: AnyClass?
  private let own = _ApxSceneDelegate.made()
  private static func made() -> (NSObject & UISceneDelegate)? {
    guard let c = ownClass else { return nil }
    if let t = c as? (NSObject & UISceneDelegate).Type { return t.init() }
    _apxGap("a scene delegate that is no NSObject with UISceneDelegate, \(c)"); return nil
  }
  var window: UIWindow?
  override func responds(to s: Selector!) -> Bool { super.responds(to: s) || own?.responds(to: s) == true }
  override func forwardingTarget(for s: Selector!) -> Any? { own?.responds(to: s) == true ? own : super.forwardingTarget(for: s) }

  func scene(_ scene: UIScene, willConnectTo s: UISceneSession, options o: UIScene.ConnectionOptions) {
    guard let scene = scene as? UIWindowScene else { return }
    let w = UIWindow(windowScene: scene)
    window = w
    // A delegate that brings a scene of its own shows that one, any other the app's.
    if let own = own as? any UIHostingSceneDelegate { _apxHost(own) }
    guard let runner = _ApxAppRunner.hosted ?? _ApxAppRunner.shared else { return }
    runner.show(in: w, own)
    own?.scene?(scene, willConnectTo: s, options: o)
    for c in o.urlContexts { _ApxAppRunner.open(c.url) }
    for a in o.userActivities { _ApxAppRunner.continue(a) }
  }
  func scene(_ scene: UIScene, openURLContexts c: Set<UIOpenURLContext>) {
    own?.scene?(scene, openURLContexts: c)
    for c in c { _ApxAppRunner.open(c.url) }
  }
  func scene(_ scene: UIScene, continue a: NSUserActivity) {
    own?.scene?(scene, continue: a)
    _ApxAppRunner.continue(a)
  }
}

// MARK: What an app is opened with

struct _ApxEventModifier: ViewModifier {
  typealias Body = Never
  var open: ((URL) -> Void)?, activity: String?, go: ((NSUserActivity) -> Void)?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxEventNode ?? _ApxEventNode(cx)
    n.context = cx; n.open = m.open; n.activity = m.activity; n.go = m.go
    n.only(c, cx); return n
  }
}
/// UNDOCUMENTED: with several handlers on the screen each is called.
final class _ApxEventNode: _ApxNode { var open: ((URL) -> Void)?, activity: String?, go: ((NSUserActivity) -> Void)? }
extension View {
  nonisolated public func onOpenURL(perform action: @escaping (URL) -> Void) -> some View { modifier(_ApxEventModifier(open: action)) }
  nonisolated public func onContinueUserActivity(_ activityType: String, perform action: @escaping (NSUserActivity) -> Void) -> some View { modifier(_ApxEventModifier(activity: activityType, go: action)) }
}
#endif

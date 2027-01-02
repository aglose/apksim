// The application's and scene's delegates, with tabs, appearance and background work.
import UIKit
import UserNotifications

@main
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  var window: UIWindow?

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let window = UIWindow(frame: UIScreen.main.bounds)
    let tabs = UITabBarController()
    let home = UINavigationController(rootViewController: UIViewController())
    home.tabBarItem = UITabBarItem(title: "Home", image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
    home.tabBarItem.badgeValue = "3"
    tabs.viewControllers = [home, UINavigationController(rootViewController: UIPageViewController(transitionStyle: .scroll,
                                                                                                 navigationOrientation: .horizontal))]
    window.rootViewController = tabs
    window.tintColor = .systemPink
    window.makeKeyAndVisible()
    self.window = window

    let appearance = UINavigationBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
    appearance.shadowColor = nil
    UINavigationBar.appearance().standardAppearance = appearance
    UINavigationBar.appearance().scrollEdgeAppearance = appearance
    UITabBar.appearance().isTranslucent = false

    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
      guard granted, error == nil else { return }
      DispatchQueue.main.async { application.registerForRemoteNotifications() }
    }
    let content = UNMutableNotificationContent()
    content.title = "Title"
    content.sound = .default
    content.badge = 1
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
    center.add(UNNotificationRequest(identifier: "a", content: content, trigger: trigger)) { error in print(error as Any) }
    return launchOptions?[.url] == nil
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    print(deviceToken.map { String(format: "%02x", $0) }.joined())
  }
  func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    options[.sourceApplication] is String
  }
  func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                   options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
  }
  func applicationDidEnterBackground(_ application: UIApplication) {
    var task = UIBackgroundTaskIdentifier.invalid
    task = application.beginBackgroundTask(withName: "save") { application.endBackgroundTask(task); task = .invalid }
  }
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .list, .sound])
  }
  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    print(response.notification.request.content.userInfo, response.actionIdentifier == UNNotificationDefaultActionIdentifier)
  }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    guard let windowScene = scene as? UIWindowScene else { return }
    window = UIWindow(windowScene: windowScene)
    window?.rootViewController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController()
    window?.overrideUserInterfaceStyle = .dark
    window?.makeKeyAndVisible()
    if let context = connectionOptions.urlContexts.first { print(context.url) }
  }
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {}
  func sceneDidBecomeActive(_ scene: UIScene) {}
}

@MainActor func everyday(_ controller: UIViewController) async {
  if let url = URL(string: UIApplication.openSettingsURLString), UIApplication.shared.canOpenURL(url) {
    UIApplication.shared.open(url, options: [:], completionHandler: nil)
  }
  let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
  print(window?.safeAreaInsets.top ?? 0, UIDevice.current.userInterfaceIdiom == .pad, UIDevice.current.systemVersion)
  UIPasteboard.general.string = UIDevice.current.identifierForVendor?.uuidString
  let share = UIActivityViewController(activityItems: ["text", URL(fileURLWithPath: "/")], applicationActivities: nil)
  share.excludedActivityTypes = [.assignToContact, .print]
  share.completionWithItemsHandler = { type, completed, items, error in print(type == .copyToPasteboard, completed, items as Any, error as Any) }
  controller.present(share, animated: true)
  UIApplication.shared.isIdleTimerDisabled = true
  UIAccessibility.post(notification: .announcement, argument: "Done")
  controller.view.isAccessibilityElement = true
  controller.view.accessibilityLabel = "Label"
  controller.view.accessibilityTraits = [.button, .selected]
  print(UIAccessibility.isVoiceOverRunning, UIAccessibility.isReduceMotionEnabled)
  let settings = await UNUserNotificationCenter.current().notificationSettings()
  print(settings.authorizationStatus == .authorized)
  let search = UISearchController(searchResultsController: nil)
  search.searchResultsUpdater = nil
  search.obscuresBackgroundDuringPresentation = false
  controller.navigationItem.searchController = search
  controller.definesPresentationContext = true
  controller.toolbarItems = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)]
  UIView.animate(withDuration: 0.2) { controller.view.alpha = 1 }
  controller.setNeedsStatusBarAppearanceUpdate()
}

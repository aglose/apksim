import CoreData
import SwiftUI
import UserNotifications

@main
struct StreaksApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    private let store = HabitStore.shared

    var body: some Scene {
        WindowGroup {
            HabitListView()
                .environment(\.managedObjectContext, store.container.viewContext)
                .environmentObject(delegate.router)
        }
        .onChange(of: phase) { _, new in
            if new == .background { store.save() }
        }
    }
}

@MainActor
final class Router: ObservableObject {
    @Published var path: [UUID] = []
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let router = Router()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let text = response.notification.request.content.userInfo["habit"] as? String, let id = UUID(uuidString: text) {
            router.path = [id]
        }
    }
}

import UserNotifications

enum Reminders {
    enum Failure: Error { case denied }

    static func schedule(id: UUID, name: String, at time: DateComponents) async throws {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound, .badge]) else { throw Failure.denied }
        let content = UNMutableNotificationContent()
        content.title = "Time for \(name)"
        content.body = "Keep the streak alive."
        content.sound = .default
        content.userInfo = ["habit": id.uuidString]
        content.interruptionLevel = .active
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)
        try await center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: trigger))
    }

    static func remindSoon(id: UUID, name: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Time for \(name)"
        content.body = "Just a minute of it."
        content.userInfo = ["habit": id.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "soon", content: content, trigger: trigger))
    }

    static func cancel(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    static func next(id: UUID) async -> Date? {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let trigger = pending.first { $0.identifier == id.uuidString }?.trigger as? UNCalendarNotificationTrigger
        return trigger?.nextTriggerDate()
    }
}

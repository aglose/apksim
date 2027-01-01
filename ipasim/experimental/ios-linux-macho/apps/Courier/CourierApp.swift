import SwiftUI

@main
struct CourierApp: App {
    @State private var store = MailStore(messages: Message.samples)

    var body: some Scene {
        WindowGroup {
            MailRootView()
                .environment(store)
                .tint(.indigo)
        }
    }
}

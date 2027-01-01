import SwiftUI

@main
struct ParlorApp: App {
    @State private var model = ParlorModel(service: LocalChatService())

    var body: some Scene {
        WindowGroup {
            RoomsView()
                .environment(model)
                .task { await model.listen() }
        }
    }
}

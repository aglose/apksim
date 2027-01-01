import SwiftUI

@main
struct TurntableApp: App {
    @State private var player = Player()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(player)
                .preferredColorScheme(.dark)
        }
    }
}

import SwiftUI

// The smallest SwiftUI app: one text in one window. Nothing changes and nothing is tapped.
@main
struct HelloUIApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Hello from SwiftUI")
        }
    }
}

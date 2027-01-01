import SwiftUI

@main
struct CounterApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

/// @State, buttons, stacks, a condition in a body, and modifiers. The same view that most tutorials begin with.
struct ContentView: View {
    @State private var count = 0
    @State private var step = 1

    var body: some View {
        VStack(spacing: 20) {
            Text("Count: \(count)")
                .font(.largeTitle)
                .foregroundColor(count < 0 ? .red : .primary)
            if count >= 10 {
                Text("That is a lot")
            }
            HStack(spacing: 24) {
                Button("Less") { count -= step }
                Button("More") { count += step }
                    .buttonStyle(.borderedProminent)
            }
            Stepper("Step \(step)", value: $step, in: 1...9)
                .frame(maxWidth: 240)
            Button(role: .destructive) {
                withAnimation { count = 0 }
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
            }
            .disabled(count == 0)
        }
        .padding()
    }
}

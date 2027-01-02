import SwiftUI

// async/await in an app: an actor, a task group, an async stream, a model on the main actor, and Combine for the search field.
@main
struct QuotesApp: App {
    @StateObject private var model = QuotesModel()

    var body: some Scene {
        WindowGroup {
            QuotesView(model: model)
                .onOpenURL { url in  // quotesfixture://open?server=http://127.0.0.1:8080
                    let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    if let server = parts?.queryItems?.first?.value.flatMap(URL.init(string:)) { model.open(server) }
                }
        }
    }
}

struct QuotesView: View {
    @ObservedObject var model: QuotesModel

    var body: some View {
        NavigationView {
            Group {
                switch model.phase {
                case .waiting:
                    Text("No server yet")
                case .loading:
                    ProgressView("Loading")
                case .failed(let why):
                    VStack {
                        Text(why)
                        Button("Try Again") { Task { await model.load() } }
                    }
                case .loaded:
                    list
                }
            }
            .navigationTitle("Quotes")
        }
        .navigationViewStyle(.stack)
    }

    private var list: some View {
        List {
            Text(model.ticks > 2 ? "The clock runs" : "The clock starts")
            ForEach(model.shown) { quote in
                VStack(alignment: .leading) {
                    HStack {
                        Text(quote.symbol).bold()
                        Spacer()
                        Text(quote.price, format: .number.precision(.fractionLength(2)))
                        Text(quote.change, format: .percent.precision(.fractionLength(1)))
                            .foregroundColor(quote.change < 0 ? .red : .green)
                    }
                    if let details = model.names[quote.symbol] {
                        Text("\(details.name), high \(details.history.max() ?? 0, specifier: "%.0f")").font(.caption)
                    }
                }
            }
        }
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always))
        .refreshable { await model.load() }
        .task { await model.countTicks() }
    }
}

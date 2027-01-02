import SwiftUI

@main
struct WayfarerApp: App {
    private let dependencies = Dependencies.live
    @StateObject private var router = Router()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.dependencies, dependencies)
                .environmentObject(router)
                .environmentObject(dependencies.preferences)
                .onOpenURL { router.open($0) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var router: Router
    @Environment(\.dependencies) private var dependencies

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.path) {
                PlaceListView(model: PlaceListModel(places: dependencies.places, journal: dependencies.journal))
                    .navigationDestination(for: Place.ID.self) { id in
                        PlaceDetailView(model: PlaceDetailModel(id: id, places: dependencies.places, journal: dependencies.journal))
                    }
            }
            .tabItem { Label("tab.places", systemImage: "map") }
            .tag(Router.Tab.places)
            JournalView(model: JournalModel(places: dependencies.places, journal: dependencies.journal))
                .tabItem { Label("tab.journal", systemImage: "book") }
                .tag(Router.Tab.journal)
            SettingsView()
                .tabItem { Label("tab.settings", systemImage: "gear") }
                .tag(Router.Tab.settings)
        }
        .alert("link.unknown", isPresented: Binding(get: { router.unknownLink != nil }, set: { if !$0 { router.unknownLink = nil } })) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(verbatim: router.unknownLink?.absoluteString ?? "")
        }
    }
}

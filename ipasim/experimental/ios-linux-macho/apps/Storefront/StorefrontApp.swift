import SwiftUI

@main
struct StorefrontApp: App {
    @State private var catalog = Catalog()
    @State private var cart = Cart()
    @AppStorage("wantsDarkMode") private var wantsDarkMode = false

    var body: some Scene {
        WindowGroup {
            ShopTabs()
                .environment(catalog)
                .environment(cart)
                .preferredColorScheme(wantsDarkMode ? .dark : nil)
                .task { await catalog.load() }
        }
    }
}

struct ShopTabs: View {
    enum Tab: String { case browse, favorites, cart }

    @Environment(Cart.self) private var cart
    @SceneStorage("tab") private var tab = Tab.browse

    var body: some View {
        TabView(selection: $tab) {
            BrowseView()
                .tabItem { Label("Browse", systemImage: "square.grid.2x2") }
                .tag(Tab.browse)
            FavoritesView(browse: { tab = .browse })
                .tabItem { Label("Favorites", systemImage: "heart") }
                .tag(Tab.favorites)
            CartView(browse: { tab = .browse })
                .tabItem { Label("Cart", systemImage: "cart") }
                .badge(cart.count)
                .tag(Tab.cart)
        }
    }
}

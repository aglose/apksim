import SwiftUI

struct ProductView: View {
    @Environment(Catalog.self) private var catalog
    @Environment(Cart.self) private var cart
    let product: Product
    @State private var quantity = 1
    @State private var additions = 0

    private var related: [Product] {
        catalog.products.filter { $0.category == product.category && $0.id != product.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProductImage(product: product).frame(maxWidth: 280).frame(maxWidth: .infinity)
                HStack(alignment: .firstTextBaseline) {
                    Text(product.name).font(.title.bold())
                    Spacer()
                    Text(product.price * Decimal(quantity), format: .currency(code: "EUR"))
                        .font(.title3)
                        .contentTransition(.numericText())
                }
                ForEach(product.details, id: \.self) { Label($0, systemImage: "checkmark") }
                Stepper("Quantity: \(quantity)", value: $quantity.animation(), in: 1...max(product.stock, 1))
                    .disabled(product.stock == 0)
                if !related.isEmpty {
                    Text("You May Also Like").font(.headline)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(related) { other in
                                NavigationLink(value: other) {
                                    VStack {
                                        ProductImage(product: other)
                                        Text(other.name).font(.caption)
                                    }
                                }
                                .containerRelativeFrame(.horizontal, count: 5, span: 2, spacing: 12)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .frame(height: 170)
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                cart.add(product, quantity: quantity)
                additions += 1
            } label: {
                Text(product.stock == 0 ? "Sold Out" : "Add to Cart").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(product.stock == 0)
            .padding()
            .background(.bar)
        }
        .sensoryFeedback(.success, trigger: additions)
        .navigationTitle(product.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: product.name, subject: Text("Look at this"))
        }
    }
}

struct FavoritesView: View {
    @Environment(Catalog.self) private var catalog
    let browse: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(catalog.products.filter(catalog.isFavorite)) { product in
                    NavigationLink(product.name) { ProductView(product: product) }
                }
                .onDelete { offsets in
                    let shown = catalog.products.filter(catalog.isFavorite)
                    offsets.forEach { catalog.favorites.remove(shown[$0].id) }
                }
            }
            .overlay {
                if catalog.favorites.isEmpty {
                    ContentUnavailableView {
                        Label("No Favorites", systemImage: "heart")
                    } description: {
                        Text("Tap the heart of a product to find it here.")
                    } actions: {
                        Button("Browse Products", action: browse)
                    }
                }
            }
            .navigationTitle("Favorites")
        }
    }
}

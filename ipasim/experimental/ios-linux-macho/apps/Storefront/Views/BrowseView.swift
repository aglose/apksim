import SwiftUI

struct BrowseView: View {
    @Environment(Catalog.self) private var catalog
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16)]

    var body: some View {
        @Bindable var catalog = catalog
        NavigationStack {
            ScrollView {
                CategoryBar(selection: $catalog.category.animation())
                switch catalog.state {
                case .loading:
                    ProgressView("Opening the shop").padding(.top, 80)
                case .failed(let reason):
                    ContentUnavailableView("The Shop Is Closed", systemImage: "wifi.slash", description: Text(reason))
                case .loaded:
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(catalog.shown) { product in
                            NavigationLink(value: product) { ProductCard(product: product) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    if catalog.shown.isEmpty { ContentUnavailableView.search(text: catalog.query) }
                }
            }
            .navigationTitle("Storefront")
            .searchable(text: $catalog.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Products")
            .toolbar {
                Menu {
                    Picker("Sort By", selection: $catalog.order) {
                        ForEach(Catalog.Order.allCases) { Text($0.rawValue) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
            .navigationDestination(for: Product.self) { ProductView(product: $0) }
        }
    }
}

struct CategoryBar: View {
    @Binding var selection: Product.Category?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                chip("All", nil)
                ForEach(Product.Category.allCases) { chip($0.title, $0) }
            }
            .padding(.horizontal)
        }
    }

    private func chip(_ title: String, _ value: Product.Category?) -> some View {
        Button(title) { selection = value }
            .buttonStyle(ChipStyle(isOn: selection == value))
            .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}

struct ChipStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(isOn ? Color.white : .primary)
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}

struct ProductImage: View {
    let product: Product

    var body: some View {
        AsyncImage(url: product.imageURL, transaction: Transaction(animation: .easeIn(duration: 0.15))) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFit().accessibilityLabel("Photo of \(product.name)")
            case .failure: Label("No photo", systemImage: "photo").labelStyle(.titleOnly).font(.caption).foregroundStyle(.secondary)
            case .empty: ProgressView()
            @unknown default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background(.fill.tertiary)
        .clipShape(.rect(cornerRadius: 12))
    }
}

struct ProductCard: View {
    @Environment(Catalog.self) private var catalog
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProductImage(product: product)
                .overlay(alignment: .topTrailing) {
                    Button {
                        withAnimation(.bouncy) { catalog.toggleFavorite(product) }
                    } label: {
                        Image(systemName: catalog.isFavorite(product) ? "heart.fill" : "heart")
                            .padding(8)
                            .background(.regularMaterial, in: .circle)
                    }
                    .padding(6)
                    .accessibilityLabel(catalog.isFavorite(product) ? "Forget \(product.name)" : "Remember \(product.name)")
                }
            Text(product.name).font(.headline).lineLimit(1)
            HStack {
                Text(product.price, format: .currency(code: "EUR"))
                Spacer()
                if product.stock == 0 {
                    Text("Sold out").foregroundStyle(.red)
                } else {
                    Label(product.rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}

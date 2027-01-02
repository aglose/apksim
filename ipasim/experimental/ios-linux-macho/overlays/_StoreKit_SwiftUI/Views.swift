// The views that sell. There is nothing to buy: each says so in place of products, beside what the app shows itself.
import Foundation
import StoreKit
import SwiftUI

/// What stands where the products would. UNDOCUMENTED: Apple's text and its layout.
struct Unavailable: View {
    let title: LocalizedStringKey
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.headline)
            Text("The App Store isn't available here.").font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).padding()
    }
}
/// The products of some identifiers, once the store has answered.
struct Loading<Shown: View, Missing: View>: View {
    let ids: [String]?, given: [Product], shown: (Product) -> Shown, missing: Missing
    @State private var found: [Product] = []
    @State private var isDone = false
    var body: some View {
        VStack(spacing: 12) {
            if let ids {
                if isDone && found.isEmpty { missing } else if !isDone { ProgressView() } else { ForEach(found) { shown($0) } }
                Color.clear.frame(width: 0, height: 0).storeProductsTask(for: ids) { s in
                    switch s { case .loading: isDone = false; case .success(let p, _): found = p; isDone = true; case .failure: found = []; isDone = true }
                }
            } else if given.isEmpty { missing } else { ForEach(given) { shown($0) } }
        }
    }
}

public enum ProductIconPhase: Sendable {
    case loading, success(Image), unavailable, failure(any Error)
    public var promotionalIcon: Image? { if case .success(let i) = self { return i }; return nil }
    public var error: (any Error)? { if case .failure(let e) = self { return e }; return nil }
}
@MainActor @preconcurrency public struct AutomaticProductPlaceholderIcon: View {
    nonisolated init() {}
    public var body: some View { Image(systemName: "cart") }
}

@MainActor @preconcurrency public struct ProductView<Icon: View, PlaceholderIcon: View>: View {
    private let id: String?, given: Product.TaskState, icon: (Product) -> Icon, placeholder: PlaceholderIcon
    @State private var found = Product.TaskState.loading
    nonisolated private init(_ i: String?, _ p: Product?, _ f: @escaping (Product) -> Icon, _ h: PlaceholderIcon) { id = i; given = p.map { .success($0) } ?? .loading; icon = f; placeholder = h }
    private func shown(_ s: Product.TaskState) -> Offered { Offered(state: s, icon: s.product.map { AnyView(icon($0)) } ?? AnyView(placeholder)) }
    public var body: some View { if let id { shown(found).storeProductTask(for: id) { found = $0 } } else { shown(given) } }

    /// The standard look, for a style that only adds to it.
    nonisolated public init(_ configuration: ProductViewStyleConfiguration) where Icon == ProductViewStyleConfiguration.Icon, PlaceholderIcon == ProductViewStyleConfiguration.Icon {
        id = nil; given = configuration.state; placeholder = configuration.icon
        icon = { _ in configuration.icon }
    }
    nonisolated public init(id: Product.ID, @ViewBuilder icon: @escaping (ProductIconPhase) -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        self.init(id, nil, { _ in icon(.unavailable) }, placeholderIcon())
    }
    nonisolated public init(id: Product.ID, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: () -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        let i = icon()
        self.init(id, nil, { _ in i }, placeholderIcon())
    }
    nonisolated public init(id: Product.ID, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: () -> Icon) where PlaceholderIcon == AutomaticProductPlaceholderIcon {
        let i = icon()
        self.init(id, nil, { _ in i }, AutomaticProductPlaceholderIcon())
    }
    nonisolated public init(id: Product.ID, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView { self.init(id, nil, { _ in EmptyView() }, EmptyView()) }
    nonisolated public init(_ product: Product, @ViewBuilder icon: @escaping (ProductIconPhase) -> Icon) where PlaceholderIcon == EmptyView { self.init(nil, product, { _ in icon(.unavailable) }, EmptyView()) }
    nonisolated public init(_ product: Product, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: () -> Icon) where PlaceholderIcon == EmptyView {
        let i = icon()
        self.init(nil, product, { _ in i }, EmptyView())
    }
    nonisolated public init(_ product: Product, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView { self.init(nil, product, { _ in EmptyView() }, EmptyView()) }
}

@MainActor @preconcurrency public struct StoreView<Icon: View, PlaceholderIcon: View>: View {
    private let ids: [String]?, products: [Product], icon: (Product) -> Icon, placeholder: PlaceholderIcon
    nonisolated private init(_ i: [String]?, _ p: [Product], _ f: @escaping (Product) -> Icon, _ h: PlaceholderIcon) { ids = i; products = p; icon = f; placeholder = h }
    public var body: some View {
        ScrollView {
            Loading(ids: ids, given: products, shown: { Offered(state: .success($0), icon: AnyView(icon($0))) }, missing: Unavailable(title: "Store Unavailable")).padding()
            StoreButtons(isSubscription: false)
        }
    }
    nonisolated public init(ids: some Collection<String>, @ViewBuilder icon: @escaping (Product, ProductIconPhase) -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        self.init(Array(ids), [], { icon($0, .unavailable) }, placeholderIcon())
    }
    nonisolated public init(ids: some Collection<String>, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: @escaping (Product) -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        self.init(Array(ids), [], icon, placeholderIcon())
    }
    nonisolated public init(ids: some Collection<String>, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: @escaping (Product) -> Icon) where PlaceholderIcon == AutomaticProductPlaceholderIcon {
        self.init(Array(ids), [], icon, AutomaticProductPlaceholderIcon())
    }
    nonisolated public init(ids: some Collection<String>, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView { self.init(Array(ids), [], { _ in EmptyView() }, EmptyView()) }
    nonisolated public init(products: some Collection<Product>, @ViewBuilder icon: @escaping (Product, ProductIconPhase) -> Icon) where PlaceholderIcon == EmptyView {
        self.init(nil, Array(products), { icon($0, .unavailable) }, EmptyView())
    }
    nonisolated public init(products: some Collection<Product>, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: @escaping (Product) -> Icon) where PlaceholderIcon == EmptyView {
        self.init(nil, Array(products), icon, EmptyView())
    }
    nonisolated public init(products: some Collection<Product>, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView {
        self.init(nil, Array(products), { _ in EmptyView() }, EmptyView())
    }
}

/// UNDOCUMENTED: what it shows; the name of the subscription group on a real device, which only the store knows.
@MainActor @preconcurrency public struct AutomaticSubscriptionStoreMarketingContent: View {
    nonisolated init() {}
    public var body: some View { EmptyView() }
}
@MainActor @preconcurrency public struct SubscriptionStoreView<Content: View>: View {
    private let ids: [String]?, products: [Product], marketing: Content
    nonisolated private init(_ i: [String]?, _ p: [Product], _ m: Content) { ids = i; products = p; marketing = m }
    public var body: some View {
        ScrollView {
            marketing
            Loading(ids: ids, given: products, shown: { Offered(state: .success($0), icon: AnyView(EmptyView())) }, missing: Unavailable(title: "Subscription Unavailable")).padding()
            StoreButtons(isSubscription: true)
        }
    }
    // A group's subscriptions are known to the store alone.
    nonisolated public init(groupID: String, visibleRelationships: Product.SubscriptionRelationship = .all) where Content == AutomaticSubscriptionStoreMarketingContent {
        self.init([], [], AutomaticSubscriptionStoreMarketingContent())
    }
    nonisolated public init(groupID: String, visibleRelationships: Product.SubscriptionRelationship = .all, @ViewBuilder marketingContent: () -> Content) { self.init([], [], marketingContent()) }
    nonisolated public init<C: StoreContent>(groupID: String, visibleRelationships: Product.SubscriptionRelationship = .all, @StoreContentBuilder content: () -> C) where Content == SubscriptionStoreContentView<C> {
        self.init([], [], SubscriptionStoreContentView(content: content()))
    }
    nonisolated public init(productIDs: some Collection<String>) where Content == AutomaticSubscriptionStoreMarketingContent { self.init(Array(productIDs), [], AutomaticSubscriptionStoreMarketingContent()) }
    nonisolated public init(productIDs: some Collection<String>, @ViewBuilder marketingContent: () -> Content) { self.init(Array(productIDs), [], marketingContent()) }
    nonisolated public init<C: StoreContent>(productIDs: some Collection<String>, @StoreContentBuilder content: () -> C) where Content == SubscriptionStoreContentView<C> {
        self.init(Array(productIDs), [], SubscriptionStoreContentView(content: content()))
    }
    nonisolated public init(subscriptions: some Collection<Product>) where Content == AutomaticSubscriptionStoreMarketingContent { self.init(nil, Array(subscriptions), AutomaticSubscriptionStoreMarketingContent()) }
    nonisolated public init(subscriptions: some Collection<Product>, @ViewBuilder marketingContent: () -> Content) { self.init(nil, Array(subscriptions), marketingContent()) }
    nonisolated public init<C: StoreContent>(subscriptions: some Collection<Product>, @StoreContentBuilder content: () -> C) where Content == SubscriptionStoreContentView<C> {
        self.init(nil, Array(subscriptions), SubscriptionStoreContentView(content: content()))
    }
}

// MARK: Buttons of a store

public struct StoreButtonKind: Sendable {
    let name: String
    public static var cancellation: Self { Self(name: "cancellation") }
    public static var restorePurchases: Self { Self(name: "restorePurchases") }
    public static var redeemCode: Self { Self(name: "redeemCode") }
    public static var signIn: Self { Self(name: "signIn") }
    public static var policies: Self { Self(name: "policies") }
}
public struct SubscriptionStorePolicyKind: Hashable, Sendable {
    let name: String
    public static var privacyPolicy: Self { Self(name: "Privacy Policy") }
    public static var termsOfService: Self { Self(name: "Terms of Service") }
}
struct StoreButtonsKey: EnvironmentKey { static let defaultValue: [String: Visibility] = [:] }
struct PoliciesKey: EnvironmentKey { static let defaultValue: [SubscriptionStorePolicyKind: URL] = [:] }
struct PolicyViewsKey: EnvironmentKey { static let defaultValue: [SubscriptionStorePolicyKind: AnyView] = [:] }
struct SignInKey: EnvironmentKey { static let defaultValue: (() -> ())? = nil }
extension EnvironmentValues {
    /// By the names of the kinds.
    var storeButtons: [String: Visibility] { get { self[StoreButtonsKey.self] } set { self[StoreButtonsKey.self] = newValue } }
    var storePolicies: [SubscriptionStorePolicyKind: URL] { get { self[PoliciesKey.self] } set { self[PoliciesKey.self] = newValue } }
    var storePolicyViews: [SubscriptionStorePolicyKind: AnyView] { get { self[PolicyViewsKey.self] } set { self[PolicyViewsKey.self] = newValue } }
    var storeSignIn: (() -> ())? { get { self[SignInKey.self] } set { self[SignInKey.self] = newValue } }
}
/// UNDOCUMENTED: their places. Close is there when the store is presented, the policies when the app says where they are; the others when asked for.
struct StoreButtons: View {
    let isSubscription: Bool
    @Environment(\.storeButtons) private var visible
    @Environment(\.storePolicies) private var policies
    @Environment(\.storePolicyViews) private var policyViews
    @Environment(\.storeSignIn) private var signIn
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var policy: SubscriptionStorePolicyKind?
    private func shows(_ k: StoreButtonKind, else automatic: Bool) -> Bool { switch visible[k.name] ?? .automatic { case .visible: return true; case .hidden: return false; default: return automatic } }
    var body: some View {
        VStack(spacing: 12) {
            if isSubscription, shows(.signIn, else: true), let signIn { Button("Sign In", action: signIn) }
            if shows(.restorePurchases, else: false) { Button("Restore Purchases") { Task { do { try await AppStore.sync() } catch { NSLog("purchases cannot be restored: %@", String(describing: error)) } } } }
            if shows(.redeemCode, else: false) { Button("Redeem Code") { gap("redeeming a code") } }
            if isSubscription, shows(.policies, else: true) {
                ForEach([SubscriptionStorePolicyKind.termsOfService, .privacyPolicy], id: \.self) { k in
                    if let url = policies[k] { Button(k.name) { openURL(url) } } else if policyViews[k] != nil { Button(k.name) { policy = policy == k ? nil : k } }
                }
                if let policy, let view = policyViews[policy] { view }
            }
            if shows(.cancellation, else: isPresented) { Button("Close") { dismiss() } }
        }
        .padding()
    }
}
extension View {
    nonisolated public func storeButton(_ visibility: Visibility, for buttonKinds: StoreButtonKind...) -> some View { transformEnvironment(\.storeButtons) { for k in buttonKinds { $0[k.name] = visibility } } }
    nonisolated public func subscriptionStorePolicyDestination(url: URL, for button: SubscriptionStorePolicyKind) -> some View { transformEnvironment(\.storePolicies) { $0[button] = url } }
    nonisolated public func subscriptionStorePolicyDestination(for button: SubscriptionStorePolicyKind, @ViewBuilder destination: () -> some View) -> some View {
        let v = AnyView(destination())
        return transformEnvironment(\.storePolicyViews) { $0[button] = v }
    }
    nonisolated public func subscriptionStoreSignInAction(_ action: (() -> ())?) -> some View { environment(\.storeSignIn, action) }
}

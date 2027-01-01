// How a product looks. A style of the app's own gets the states that StoreKit's tasks report, which here end with `unavailable`.
import StoreKit
import SwiftUI
import UIKit

public struct ProductViewStyleConfiguration {
    @MainActor @preconcurrency public struct Icon: View {
        let icon: AnyView
        nonisolated init(_ i: AnyView) { icon = i }
        public var body: some View { icon }
    }
    public let state: Product.TaskState, icon: Icon, hasCurrentEntitlement: Bool, descriptionVisibility: Visibility
    let buy: @MainActor (Product) -> Void
    public var product: Product? { state.product }
    public func purchase() {
        guard let product else { return }
        let buy = buy
        Task { @MainActor in buy(product) }
    }
}
@MainActor @preconcurrency public protocol ProductViewStyle {
    associatedtype Body: View
    typealias Configuration = ProductViewStyleConfiguration
    @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
}
/// The styles of the library differ in their spacing alone here. UNDOCUMENTED: how they look on a device beyond compact, regular and large.
struct Plain: View {
    let configuration: ProductViewStyleConfiguration, scale: Double
    @Environment(\.productDescriptionVisibility) private var description
    var body: some View {
        switch configuration.state {
        case .success(let p):
            HStack(spacing: 12 * scale) {
                configuration.icon
                VStack(alignment: .leading) { Text(p.displayName).font(.headline); if description != .hidden { Text(p.description).font(.subheadline) } }
                Spacer()
                Button(p.displayPrice) { configuration.purchase() }
            }
        case .loading: ProgressView()
        default: HStack { configuration.icon; Unavailable(title: "Product Unavailable") }
        }
    }
}
@MainActor @preconcurrency public struct AutomaticProductViewStyle: ProductViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Plain(configuration: configuration, scale: 1) } }
@MainActor @preconcurrency public struct CompactProductViewStyle: ProductViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Plain(configuration: configuration, scale: 0.7) } }
@MainActor @preconcurrency public struct RegularProductViewStyle: ProductViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Plain(configuration: configuration, scale: 1) } }
@MainActor @preconcurrency public struct LargeProductViewStyle: ProductViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { Plain(configuration: configuration, scale: 1.5) } }
extension ProductViewStyle where Self == AutomaticProductViewStyle { public static var automatic: AutomaticProductViewStyle { .init() } }
extension ProductViewStyle where Self == CompactProductViewStyle { public static var compact: CompactProductViewStyle { .init() } }
extension ProductViewStyle where Self == RegularProductViewStyle { public static var regular: RegularProductViewStyle { .init() } }
extension ProductViewStyle where Self == LargeProductViewStyle { public static var large: LargeProductViewStyle { .init() } }

struct Styled: @unchecked Sendable { let body: @MainActor (ProductViewStyleConfiguration) -> AnyView }
private struct StyleKey: EnvironmentKey { static let defaultValue = Styled { AnyView(Plain(configuration: $0, scale: 1)) } }
private struct DescriptionKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
extension EnvironmentValues {
    var productStyle: Styled { get { self[StyleKey.self] } set { self[StyleKey.self] = newValue } }
    var productDescriptionVisibility: Visibility { get { self[DescriptionKey.self] } set { self[DescriptionKey.self] = newValue } }
}
extension View {
    nonisolated public func productViewStyle(_ style: some ProductViewStyle) -> some View {
        nonisolated(unsafe) let style = style
        return environment(\.productStyle, Styled { AnyView(style.makeBody(configuration: $0)) })
    }
    nonisolated public func productDescription(_ visibility: Visibility) -> some View { environment(\.productDescriptionVisibility, visibility) }
}

/// One product, in whichever state it is.
struct Offered: View {
    let state: Product.TaskState, icon: AnyView
    @Environment(\.productStyle) private var style
    @Environment(\.purchase) private var purchase
    @Environment(\.productDescriptionVisibility) private var description
    @State private var isOwned = false
    var body: some View {
        let purchase = purchase
        style.body(ProductViewStyleConfiguration(state: state, icon: .init(icon), hasCurrentEntitlement: isOwned, descriptionVisibility: description) { p in
            Task { do { _ = try await purchase(p) } catch { NSLog("the purchase failed: %@", String(describing: error)) } }
        })
        .currentEntitlementTask(for: state.product?.id ?? "") { isOwned = $0.transaction != nil }
    }
}

// The controls of a subscription store. It never has options here, so no style is asked for a body.
public struct SubscriptionStoreControlStyleConfiguration {
    public var allOptions: [Product] { [] }
}
@MainActor @preconcurrency public protocol SubscriptionStoreControlStyle {
    associatedtype Body: View
    typealias Configuration = SubscriptionStoreControlStyleConfiguration
    @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
}
@MainActor @preconcurrency public struct AutomaticSubscriptionStoreControlStyle: SubscriptionStoreControlStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
@MainActor @preconcurrency public struct ButtonsSubscriptionStoreControlStyle: SubscriptionStoreControlStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
@MainActor @preconcurrency public struct PickerSubscriptionStoreControlStyle: SubscriptionStoreControlStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
@MainActor @preconcurrency public struct ProminentPickerSubscriptionStoreControlStyle: SubscriptionStoreControlStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
extension SubscriptionStoreControlStyle where Self == AutomaticSubscriptionStoreControlStyle { public static var automatic: AutomaticSubscriptionStoreControlStyle { .init() } }
extension SubscriptionStoreControlStyle where Self == ButtonsSubscriptionStoreControlStyle { public static var buttons: ButtonsSubscriptionStoreControlStyle { .init() } }
extension SubscriptionStoreControlStyle where Self == PickerSubscriptionStoreControlStyle { public static var picker: PickerSubscriptionStoreControlStyle { .init() } }
extension SubscriptionStoreControlStyle where Self == ProminentPickerSubscriptionStoreControlStyle { public static var prominentPicker: ProminentPickerSubscriptionStoreControlStyle { .init() } }
extension View { nonisolated public func subscriptionStoreControlStyle(_ style: some SubscriptionStoreControlStyle) -> some View { self } }

extension ContainerBackgroundPlacement {
    private static func named(_ n: String) -> Self { var p = navigation; p._apx.name = n; return p }
    public static var subscriptionStore: ContainerBackgroundPlacement { named("subscriptionStore") }
    public static var subscriptionStoreHeader: ContainerBackgroundPlacement { named("subscriptionStoreHeader") }
    public static var subscriptionStoreFullHeight: ContainerBackgroundPlacement { named("subscriptionStoreFullHeight") }
}

/// The App Store sends no message here that could be shown.
@MainActor @preconcurrency public struct DisplayMessageAction {
    nonisolated init() {}
    public func callAsFunction(_ message: Message) throws {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene else { throw StoreKitError.unsupported }
        try message.display(in: scene)
    }
}
private struct MessageKey: EnvironmentKey { static let defaultValue = DisplayMessageAction() }
extension EnvironmentValues { public var displayStoreKitMessage: DisplayMessageAction { self[MessageKey.self] } }

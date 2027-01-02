// StoreContent: how a subscription store divides its options, which are none here. Its marketing content is shown.
import StoreKit
import SwiftUI

@MainActor @preconcurrency public protocol StoreContent {
    associatedtype Body: StoreContent
    @StoreContentBuilder var body: Self.Body { get }
}
extension Never: StoreContent {}
/// Our own pieces: the views they bring.
protocol Piece: StoreContent { @MainActor var views: [AnyView] { get } }
extension Piece { public var body: Never { fatalError("no body") } }
@MainActor private func views<C: StoreContent>(of c: C) -> [AnyView] {
    if let p = c as? any Piece { return p.views }
    if C.Body.self == Never.self { gap("store content of the type \(C.self)"); return [] }
    return views(of: c.body)
}
@MainActor @preconcurrency public struct SubscriptionStoreContentView<Content: StoreContent>: View {
    let content: Content
    nonisolated init(content: Content) { self.content = content }
    public var body: some View { let all = views(of: content); return ForEach(all.indices, id: \.self) { all[$0] } }
}
public struct TupleStoreContent<each Content: StoreContent>: Piece {
    let parts: (repeat each Content)
    nonisolated init(_ c: repeat each Content) { parts = (repeat each c) }
    var views: [AnyView] {
        var all: [AnyView] = []
        func add<C: StoreContent>(_ c: C) { all += _StoreKit_SwiftUI.views(of: c) }
        repeat add(each parts)
        return all
    }
}
extension Optional: StoreContent, Piece where Wrapped: StoreContent {
    public typealias Body = Never
    var views: [AnyView] { map { _StoreKit_SwiftUI.views(of: $0) } ?? [] }
}
struct Either<A: StoreContent, B: StoreContent>: Piece {
    let first: A?, second: B?
    nonisolated init(_ a: A?, _ b: B?) { first = a; second = b }
    var views: [AnyView] { (first.map { _StoreKit_SwiftUI.views(of: $0) } ?? []) + (second.map { _StoreKit_SwiftUI.views(of: $0) } ?? []) }
}
@resultBuilder public struct StoreContentBuilder {
    nonisolated public static func buildExpression(_ content: some StoreContent) -> some StoreContent { content }
    nonisolated public static func buildBlock<each Content: StoreContent>(_ content: repeat each Content) -> TupleStoreContent<repeat each Content> { TupleStoreContent(repeat each content) }
    nonisolated public static func buildIf<Content: StoreContent>(_ content: Content?) -> Content? { content }
}

/// A group of options with its label and what is said about it.
@MainActor @preconcurrency public struct SubscriptionOptionGroup<Content: StoreContent, Label: View, MarketingContent: View>: Piece {
    let label: Label, marketing: MarketingContent, content: Content?
    nonisolated init(_ c: Content?, _ l: Label, _ m: MarketingContent) { content = c; label = l; marketing = m }
    var views: [AnyView] { [AnyView(VStack { label.font(.headline); marketing })] + (content.map { _StoreKit_SwiftUI.views(of: $0) } ?? []) }

    nonisolated public init(@StoreContentBuilder content: () -> Content, @ViewBuilder label: () -> Label, @ViewBuilder marketingContent: () -> MarketingContent) { self.init(content(), label(), marketingContent()) }
    nonisolated public init(isIncluded: @escaping (Product) -> Bool, @ViewBuilder label: () -> Label, @ViewBuilder marketingContent: () -> MarketingContent) where Content == Never { self.init(nil, label(), marketingContent()) }
}
extension SubscriptionOptionGroup where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, @StoreContentBuilder content: () -> Content, @ViewBuilder marketingContent: () -> MarketingContent) { self.init(content(), Text(titleKey), marketingContent()) }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, @StoreContentBuilder content: () -> Content, @ViewBuilder marketingContent: () -> MarketingContent) { self.init(content(), Text(title), marketingContent()) }
    nonisolated public init(_ titleKey: LocalizedStringKey, isIncluded: @escaping (Product) -> Bool, @ViewBuilder marketingContent: () -> MarketingContent) where Content == Never { self.init(nil, Text(titleKey), marketingContent()) }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, isIncluded: @escaping (Product) -> Bool, @ViewBuilder marketingContent: () -> MarketingContent) where Content == Never { self.init(nil, Text(title), marketingContent()) }
}
extension SubscriptionOptionGroup where Label == Text, MarketingContent == AutomaticSubscriptionStoreMarketingContent {
    nonisolated public init(_ titleKey: LocalizedStringKey, @StoreContentBuilder content: () -> Content) { self.init(content(), Text(titleKey), AutomaticSubscriptionStoreMarketingContent()) }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, @StoreContentBuilder content: () -> Content) { self.init(content(), Text(title), AutomaticSubscriptionStoreMarketingContent()) }
    nonisolated public init(_ titleKey: LocalizedStringKey, isIncluded: @escaping (Product) -> Bool) where Content == Never { self.init(nil, Text(titleKey), AutomaticSubscriptionStoreMarketingContent()) }
    @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, isIncluded: @escaping (Product) -> Bool) where Content == Never { self.init(nil, Text(title), AutomaticSubscriptionStoreMarketingContent()) }
}

// MARK: How options look. There is none whose look could change.

public struct SubscriptionStoreButtonLabel: Hashable, Sendable {
    let parts: Set<String>
    public static var automatic: Self { Self(parts: []) }
    public static var action: Self { automatic.action }
    public static var price: Self { automatic.price }
    public static var displayName: Self { automatic.displayName }
    public static var multiline: Self { automatic.multiline }
    public static var singleLine: Self { automatic.singleLine }
    public var action: Self { with("action") }
    public var price: Self { with("price") }
    public var displayName: Self { with("displayName") }
    public var multiline: Self { with("multiline") }
    public var singleLine: Self { with("singleLine") }
    private func with(_ p: String) -> Self { Self(parts: parts.union([p])) }
}
public struct SubscriptionStoreControlBackground: Sendable {
    let name: String
    public static var automatic: Self { Self(name: "automatic") }
    public static var gradientMaterial: Self { Self(name: "gradientMaterial") }
    public static var gradientMaterialOnScroll: Self { Self(name: "gradientMaterialOnScroll") }
}
extension View {
    nonisolated public func subscriptionStoreButtonLabel(_ label: SubscriptionStoreButtonLabel) -> some View { self }
    nonisolated public func subscriptionStoreControlBackground(_ backgroundStyle: SubscriptionStoreControlBackground) -> some View { self }
    nonisolated public func subscriptionStoreControlBackground(_ backgroundStyle: some ShapeStyle) -> some View { self }
    nonisolated public func subscriptionStoreControlIcon(@ViewBuilder icon: @escaping (Product, Product.SubscriptionInfo) -> some View) -> some View { self }
    nonisolated public func subscriptionStorePickerItemBackground(_ backgroundStyle: some ShapeStyle) -> some View { self }
    nonisolated public func subscriptionStorePickerItemBackground(_ backgroundStyle: some ShapeStyle, in shape: some Shape) -> some View { self }
    nonisolated public func preferredSubscriptionOffer(_ offer: @escaping (Product, Product.SubscriptionInfo, [Product.SubscriptionOffer]) -> Product.SubscriptionOffer?) -> some View { self }
    nonisolated public func productIconBorder() -> some View { self }
    nonisolated public func subscriptionStorePolicyForegroundStyle(_ style: some ShapeStyle) -> some View { gap("subscriptionStorePolicyForegroundStyle"); return self }
    nonisolated public func subscriptionStorePolicyForegroundStyle(_ primary: some ShapeStyle, _ secondary: some ShapeStyle) -> some View { gap("subscriptionStorePolicyForegroundStyle"); return self }
}

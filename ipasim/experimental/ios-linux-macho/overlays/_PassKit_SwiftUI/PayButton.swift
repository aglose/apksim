// The Apple Pay button. This device cannot pay (PKPaymentAuthorizationController.canMakePayments is false), so what a view shows then is all there is.
import Foundation
@_exported import PassKit
import SwiftUI

public struct PayWithApplePayButtonLabel: Equatable, Sendable {
    let name: String
    public static let addMoney = Self(name: "addMoney")
    public static let book = Self(name: "book")
    public static let buy = Self(name: "buy")
    public static let checkout = Self(name: "checkout")
    public static let `continue` = Self(name: "continue")
    public static let contribute = Self(name: "contribute")
    public static let donate = Self(name: "donate")
    public static let inStore = Self(name: "inStore")
    public static let order = Self(name: "order")
    public static let plain = Self(name: "plain")
    public static let reload = Self(name: "reload")
    public static let rent = Self(name: "rent")
    public static let setUp = Self(name: "setUp")
    public static let subscribe = Self(name: "subscribe")
    public static let support = Self(name: "support")
    public static let tip = Self(name: "tip")
    public static let topUp = Self(name: "topUp")
}
public struct PayWithApplePayButtonStyle: Equatable, Sendable {
    let name: String
    public static let automatic = Self(name: "automatic")
    public static let black = Self(name: "black")
    public static let white = Self(name: "white")
    public static let whiteOutline = Self(name: "whiteOutline")
}
public enum PayWithApplePayButtonPaymentAuthorizationPhase {
    case willAuthorize, didAuthorize(PKPayment, (PKPaymentAuthorizationResult) -> Void), didFinish
}

@MainActor @preconcurrency public struct PayWithApplePayButton<Fallback: View>: View {
    private let fallback: Fallback
    nonisolated private init(_ f: Fallback) { fallback = f }
    public var body: some View { fallback }

    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, action: @escaping () -> Void, @ViewBuilder fallback: () -> Fallback) { self.init(fallback()) }
    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, request: PKPaymentRequest, onPaymentAuthorizationChange: @escaping (PayWithApplePayButtonPaymentAuthorizationPhase) -> Void,
                            @ViewBuilder fallback: () -> Fallback) { self.init(fallback()) }
    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, request: PKPaymentRequest, onPaymentAuthorizationChange: @escaping (PayWithApplePayButtonPaymentAuthorizationPhase) -> Void,
                            onMerchantSessionRequested: @escaping () async -> PKPaymentRequestMerchantSessionUpdate, @ViewBuilder fallback: () -> Fallback) { self.init(fallback()) }
}
extension PayWithApplePayButton where Fallback == EmptyView {
    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, action: @escaping () -> Void) { self.init(EmptyView()) }
    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, request: PKPaymentRequest, onPaymentAuthorizationChange: @escaping (PayWithApplePayButtonPaymentAuthorizationPhase) -> Void) { self.init(EmptyView()) }
    nonisolated public init(_ label: PayWithApplePayButtonLabel = .plain, request: PKPaymentRequest, onPaymentAuthorizationChange: @escaping (PayWithApplePayButtonPaymentAuthorizationPhase) -> Void,
                            onMerchantSessionRequested: @escaping () async -> PKPaymentRequestMerchantSessionUpdate) { self.init(EmptyView()) }
}
extension View {
    /// Of a button that is not shown here.
    nonisolated public func payWithApplePayButtonStyle(_ style: PayWithApplePayButtonStyle) -> some View { self }
}

// This device has no App Store account, storefront or payment service. No public initializer
// for a product, transaction or receipt: the runner can never produce evidence of a purchase.
@_exported import StoreKit
import Foundation
import UIKit

@_silgen_name("apx_gap") private func gap(_ text: UnsafePointer<CChar>)
private func unavailable() { gap("StoreKit: no App Store service") }

private func fields(in data: Data) -> BackingValue {
  do { return try JSONDecoder().decode(BackingValue.self, from: data) }
  catch {
    gap("StoreKit: invalid JSON representation")
    return .nil
  }
}

public enum StoreKitError: Error {
  case unknown, userCancelled, networkError(URLError), systemError(Error), notAvailableInStorefront
  case notEntitled, unsupported, invalidPresentationContext
}
// UNDOCUMENTED: the texts of this file's errors.
extension StoreKitError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .unknown: return "Unable to Complete Request"
    case .userCancelled: return "The request was canceled."
    case .networkError(let error): return error.localizedDescription
    case .systemError(let error): return error.localizedDescription
    case .notAvailableInStorefront: return "The item is not available in this storefront."
    case .notEntitled: return "The app does not have the entitlement for this request."
    case .unsupported: return "This device cannot complete the request."
    case .invalidPresentationContext: return "There is no scene to show the request in."
    }
  }
}

public enum AppStore: Sendable {
  public struct Environment: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let production = Self(rawValue: "Production")
    public static let sandbox = Self(rawValue: "Sandbox")
    public static let xcode = Self(rawValue: "Xcode")
  }
  public static var canMakePayments: Bool { false }
  public static func sync() async throws { unavailable(); throw StoreKitError.unsupported }
  /// The system decides whether it asks at all, so an app cannot tell that nobody is asked here.
  @MainActor public static func requestReview(in scene: UIWindowScene) {}
  @MainActor public static func showManageSubscriptions(in scene: UIWindowScene) async throws {
    unavailable()
    throw StoreKitError.unsupported
  }
}

public struct Storefront: Identifiable, Sendable {
  public let id: String
  public let countryCode: String
  public static var current: Storefront? { get async { unavailable(); return nil } }
}

@frozen public enum VerificationResult<SignedType> {
  public enum VerificationError: LocalizedError {
    case invalidCertificateChain, invalidDeviceVerification, invalidEncoding, invalidSignature, missingRequiredProperties
    public var errorDescription: String? {
      switch self {
      case .invalidCertificateChain: return "The certificate chain of the signature is not valid."
      case .invalidDeviceVerification: return "The signed data is not for this device."
      case .invalidEncoding: return "The signed data is not encoded as it should be."
      case .invalidSignature: return "The signature does not match the data."
      case .missingRequiredProperties: return "The signed data lacks a required property."
      }
    }
  }
  case unverified(SignedType, VerificationError)
  case verified(SignedType)
  public var payloadValue: SignedType {
    get throws {
      switch self {
      case .unverified(_, let error): throw error
      case .verified(let payload): return payload
      }
    }
  }
  public var unsafePayloadValue: SignedType {
    switch self {
    case .unverified(let payload, _), .verified(let payload): return payload
    }
  }
}

extension VerificationResult: Sendable where SignedType: Sendable {}
extension VerificationResult: Equatable where SignedType: Equatable {}
extension VerificationResult: Hashable where SignedType: Hashable {}
extension VerificationResult: CustomDebugStringConvertible {
  public var debugDescription: String {
    switch self {
    case .unverified(let payload, let error): return "unverified (\(error)): \(String(reflecting: payload))"
    case .verified(let payload): return "verified: \(String(reflecting: payload))"
    }
  }
}

// VerificationResult can also hold an unverified payload. Its JWS is
// still the original string, independent of the verification outcome.
extension VerificationResult where SignedType == Transaction {
  public var jwsRepresentation: String { unsafePayloadValue.signedRepresentation }
}
extension VerificationResult where SignedType == AppTransaction {
  public var jwsRepresentation: String { unsafePayloadValue.signedRepresentation }
}
extension VerificationResult where SignedType == Product.SubscriptionInfo.RenewalInfo {
  public var jwsRepresentation: String { unsafePayloadValue.signedRepresentation }
}

public struct AppTransaction: Hashable, CustomDebugStringConvertible, Sendable {
  public var debugDescription: String { "AppTransaction(bundleID: \(bundleID), originalAppVersion: \(originalAppVersion), environment: \(environment.rawValue))" }
  fileprivate let signedRepresentation: String
  public let originalAppVersion: String
  public let originalPurchaseDate: Date
  public let bundleID: String
  public let environment: AppStore.Environment
  public static var shared: VerificationResult<AppTransaction> {
    get async throws { unavailable(); throw StoreKitError.unsupported }
  }
}

public struct Product: Identifiable, Hashable, CustomDebugStringConvertible, Sendable {
  public var debugDescription: String { String(decoding: jsonRepresentation, as: UTF8.self) }
  public let id: String
  public let displayName, displayPrice, description: String
  public let price: Decimal
  public let priceFormatStyle: Decimal.FormatStyle.Currency
  @usableFromInline var priceLocaleStorage: Locale { priceFormatStyle.locale }
  @usableFromInline var priceLocaleInternal: Locale { priceLocaleStorage }
  @usableFromInline var backing: BackingValue { fields(in: jsonRepresentation) }
  public let isFamilyShareable: Bool
  public let subscription: SubscriptionInfo?
  public let type: ProductType
  public let jsonRepresentation: Data

  public struct ProductType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let consumable = Self(rawValue: "Consumable")
    public static let nonConsumable = Self(rawValue: "Non-Consumable")
    public static let autoRenewable = Self(rawValue: "Auto-Renewable Subscription")
    public static let nonRenewable = Self(rawValue: "Non-Renewing Subscription")
  }
  public struct PurchaseOption: Hashable, CustomDebugStringConvertible, Sendable {
    public var debugDescription: String { "\(value)" }
    private enum Value: Hashable, Sendable {
      case token(UUID), quantity(Int), ask(Bool), custom(String, String)
      case winBack(SubscriptionOffer), plan(SubscriptionInfo.BillingPlanType)
      case promo(String, String, UUID, Data, Int), eligibility(String)
      case promotionalID(String), promotionalJWS(String)
    }
    public static func winBackOffer(_ offer: SubscriptionOffer) -> Self { Self(value: .winBack(offer)) }
    public static func billingPlanType(_ plan: SubscriptionInfo.BillingPlanType) -> Self { Self(value: .plan(plan)) }
    public static func promotionalOffer(offerID: String, keyID: String, nonce: UUID, signature: Data, timestamp: Int) -> Self {
      Self(value: .promo(offerID, keyID, nonce, signature, timestamp))
    }
    public static func promotionalOffer(_ offerID: String, compactJWS: String) -> [Self] {
      // The public API returns two options in the Xcode probe. Their contents are opaque.
      [Self(value: .promotionalID(offerID)), Self(value: .promotionalJWS(compactJWS))]
    }
    public static func introductoryOfferEligibility(compactJWS: String) -> Self { Self(value: .eligibility(compactJWS)) }
    private let value: Value
    public static func appAccountToken(_ token: UUID) -> Self { Self(value: .token(token)) }
    public static func quantity(_ count: Int) -> Self { Self(value: .quantity(count)) }
    public static func simulatesAskToBuyInSandbox(_ ask: Bool) -> Self { Self(value: .ask(ask)) }
    public static func custom(key: String, value: String) -> Self { Self(value: .custom(key, value)) }
  }
  public enum PurchaseResult: Sendable {
    case success(VerificationResult<Transaction>), userCancelled, pending
  }
  public static func products<C: Collection>(for identifiers: C) async throws -> [Product] where C.Element == String {
    unavailable()
    return []
  }
  public func purchase(options: Set<PurchaseOption> = []) async throws -> PurchaseResult {
    unavailable()
    throw StoreKitError.unsupported
  }
  @MainActor public func purchase<S: UIScene>(confirmIn scene: S, options: Set<PurchaseOption> = []) async throws -> PurchaseResult {
    try await purchase(options: options)
  }
}

public struct Transaction: Identifiable, Hashable, CustomDebugStringConvertible, Sendable {
  public var debugDescription: String { String(decoding: jsonRepresentation, as: UTF8.self) }
  // UNDOCUMENTED: what makes two the same. Here what the store signed.
  public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.signedRepresentation == b.signedRepresentation && a.jsonRepresentation == b.jsonRepresentation }
  public func hash(into h: inout Hasher) { h.combine(id); h.combine(signedRepresentation) }
  public let id, originalID: UInt64
  public let productID: String
  public let productType: Product.ProductType
  public let purchaseDate: Date
  public let expirationDate, revocationDate: Date?
  public let ownershipType: OwnershipType
  public let offer: Offer?
  public let offerType: OfferType?
  public let revocationReason: RevocationReason?
  public let reason: Reason
  public let billingPlanType: Product.SubscriptionInfo.BillingPlanType?
  public let purchasedQuantity: Int
  public let isUpgraded: Bool
  public let environment: AppStore.Environment
  public let storefront: Storefront
  public let subscriptionGroupID: String?
  public let jsonRepresentation: Data
  public let price: Decimal?
  public let currencyCode: String?
  @available(iOS 16, *)
  public var currency: Locale.Currency? { currencyCode.map { Locale.Currency($0) } }
  fileprivate let signedRepresentation: String
  @usableFromInline var backing: BackingValue { fields(in: jsonRepresentation) }
  @usableFromInline var priceStorage: Decimal? { price }
  @available(iOS 16, *)
  @usableFromInline var currencyStorage: Locale.Currency? { currency }

  public struct Transactions: AsyncSequence, Sendable {
    public typealias Element = VerificationResult<Transaction>
    public struct AsyncIterator: AsyncIteratorProtocol {
      public mutating func next() async -> Element? { nil }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
  }
  public static var currentEntitlements: Transactions { unavailable(); return Transactions() }
  public static var unfinished: Transactions { unavailable(); return Transactions() }
  public static var all: Transactions { unavailable(); return Transactions() }
  public static var updates: Transactions { unavailable(); return Transactions() }
  public static func latest(for productID: String) async -> VerificationResult<Transaction>? { unavailable(); return nil }
  public static func currentEntitlement(for productID: String) async -> VerificationResult<Transaction>? { unavailable(); return nil }
  public func finish() async { unavailable() }
}

// Apps switch on these values and ask for status before they display a paywall,
// even if the device has never had a transaction.
extension Product {
  public enum PurchaseError: LocalizedError {
    case invalidQuantity, invalidOfferPrice, ineligibleForOffer, productUnavailable, purchaseNotAllowed
    case invalidOfferSignature, invalidOfferIdentifier, missingOfferParameters, paymentMethodBindingConfigurationRequired
    public var errorDescription: String? {
      switch self {
      case .invalidQuantity: return "The quantity is not valid."
      case .invalidOfferPrice: return "The price of the offer is not valid."
      case .ineligibleForOffer: return "This account cannot have the offer."
      case .productUnavailable: return "The product is not available."
      case .purchaseNotAllowed: return "Purchases are not allowed."
      case .invalidOfferSignature: return "The signature of the offer is not valid."
      case .invalidOfferIdentifier: return "The identifier of the offer is not valid."
      case .missingOfferParameters: return "The offer lacks a parameter."
      case .paymentMethodBindingConfigurationRequired: return "The payment method has to be set up first."
      }
    }
  }

  public struct SubscriptionPeriod: Hashable, CustomDebugStringConvertible, Sendable {
    public enum Unit: Hashable, Comparable, CustomDebugStringConvertible, Sendable {
      case day, week, month, year
      public var debugDescription: String {
        switch self {
        case .day: "day"
        case .week: "week"
        case .month: "month"
        case .year: "year"
        }
      }
    }
    public var debugDescription: String { "\(value) \(unit)" + (value == 1 ? "" : "s") }
    public let unit: Unit
    public let value: Int
    public init(unit: Unit, value: Int) { self.unit = unit; self.value = value }
    public static let weekly = Self(unit: .week, value: 1)
    public static let monthly = Self(unit: .month, value: 1)
    public static let everyTwoMonths = Self(unit: .month, value: 2)
    public static let everyThreeMonths = Self(unit: .month, value: 3)
    public static let everySixMonths = Self(unit: .month, value: 6)
    public static let yearly = Self(unit: .year, value: 1)
  }

  public struct SubscriptionOffer: Hashable, Sendable {
    public struct OfferType: RawRepresentable, Hashable, Sendable {
      public let rawValue: String
      public init(rawValue: String) { self.rawValue = rawValue }
      public static let introductory = Self(rawValue: "IntroOffer")
      public static let promotional = Self(rawValue: "AdhocOffer")
      public static let winBack = Self(rawValue: "Winback")
    }
    public struct PaymentMode: RawRepresentable, Hashable, Sendable {
      public let rawValue: String
      public init(rawValue: String) { self.rawValue = rawValue }
      public static let payAsYouGo = Self(rawValue: "PayAsYouGo")
      public static let payUpFront = Self(rawValue: "PayUpFront")
      public static let freeTrial = Self(rawValue: "FreeTrial")
    }
    public let id: String?
    public let type: OfferType
    public let paymentMode: PaymentMode
    public let period: SubscriptionPeriod
    public let periodCount: Int
    public let displayPrice: String
    public let price: Decimal
  }

  public struct SubscriptionInfo: Hashable, Sendable {
    public let subscriptionGroupID: String
    public let subscriptionPeriod: SubscriptionPeriod
    public let introductoryOffer: SubscriptionOffer?
    public let promotionalOffers, winBackOffers: [SubscriptionOffer]
    public let pricingTerms: [PricingTerms]

    public struct CommitmentInfo: Hashable, Sendable {
      public let period: SubscriptionPeriod
    }
    public struct BillingPlanType: RawRepresentable, Hashable, Sendable {
      // UNDOCUMENTED: the raw values, and those of Message.Reason and NoticeType below: the pages say that there are some, not which.
      public let rawValue: String
      public init(rawValue: String) { self.rawValue = rawValue }
      public static let monthly = Self(rawValue: "MONTHLY")
      public static let upFront = Self(rawValue: "UP_FRONT")
    }
    public struct PricingTerms: Hashable, Sendable {
      public let commitmentInfo: CommitmentInfo
      public let billingPrice: Decimal
      public let billingDisplayPrice: String
      public let billingPlanType: BillingPlanType
      public let subscriptionOffers: [SubscriptionOffer]
    }
    public struct RenewalInfo: Hashable, CustomDebugStringConvertible, Sendable {
      public var debugDescription: String { "RenewalInfo(eligibleWinBackOfferIDs: \(eligibleWinBackOfferIDs))" }
      fileprivate let signedRepresentation: String
      public let eligibleWinBackOfferIDs: [String]
    }
    public struct RenewalState: RawRepresentable, Hashable, Sendable {
      public let rawValue: Int
      public init(rawValue: Int) { self.rawValue = rawValue }
      public static let subscribed = Self(rawValue: 1)
      public static let expired = Self(rawValue: 2)
      public static let inBillingRetryPeriod = Self(rawValue: 3)
      public static let inGracePeriod = Self(rawValue: 4)
      public static let revoked = Self(rawValue: 5)
    }
    public struct Status: Hashable, Sendable {
      public let renewalInfo: VerificationResult<RenewalInfo>
      public let transaction: VerificationResult<Transaction>
      public let state: RenewalState
      public static var all: AsyncStream<(groupID: String, statuses: [Status])> {
        unavailable()
        return AsyncStream { $0.finish() }
      }
    }
    public static func status(for groupID: String) async throws -> [Status] { unavailable(); return [] }
    public var status: [Status] { get async throws { try await Self.status(for: subscriptionGroupID) } }
    public static func isEligibleForIntroOffer(for groupID: String) async -> Bool { unavailable(); return false }
    public var isEligibleForIntroOffer: Bool { get async { await Self.isEligibleForIntroOffer(for: subscriptionGroupID) } }
  }
}

extension Transaction {
  public struct OfferType: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let introductory = Self(rawValue: 1)
    public static let promotional = Self(rawValue: 2)
    public static let code = Self(rawValue: 3)
  }
  public struct OwnershipType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let familyShared = Self(rawValue: "FAMILY_SHARED")
    public static let purchased = Self(rawValue: "PURCHASED")
  }
  public struct RevocationReason: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let developerIssue = Self(rawValue: 1)
    public static let other = Self(rawValue: 0)
  }
  public struct Reason: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let purchase = Self(rawValue: "PURCHASE")
    public static let renewal = Self(rawValue: "RENEWAL")
  }
  public enum RefundRequestStatus: Sendable { case success, userCancelled }
  @MainActor public static func beginRefundRequest(for transactionID: UInt64, in scene: UIWindowScene) async throws -> RefundRequestStatus {
    unavailable()
    throw StoreKitError.unsupported
  }
}

// Each source is finite on a device with no store. In particular, an app awaiting
// a first element at launch must not be left waiting for a service that cannot run.
extension Storefront {
  public struct Storefronts: AsyncSequence, Sendable {
    public struct AsyncIterator: AsyncIteratorProtocol {
      public mutating func next() async -> Storefront? { nil }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
  }
  public static var updates: Storefronts { unavailable(); return Storefronts() }
}

public struct PurchaseIntent: Identifiable, Equatable, Sendable {
  public let id: String
  public let product: Product
  public let offer: Product.SubscriptionOffer?
  public struct PurchaseIntents: AsyncSequence, Sendable {
    public struct AsyncIterator: AsyncIteratorProtocol {
      public mutating func next() async -> PurchaseIntent? { nil }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
  }
  public static var intents: PurchaseIntents { unavailable(); return PurchaseIntents() }
}

public struct Message: Hashable, Sendable {
  public struct Reason: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let generic = Self(rawValue: 0)
    public static let priceIncreaseConsent = Self(rawValue: 1)
    public static let billingIssue = Self(rawValue: 2)
    public static let winBackOffer = Self(rawValue: 3)
  }
  public let reason: Reason
  public struct Messages: AsyncSequence, Sendable {
    public struct AsyncIterator: AsyncIteratorProtocol {
      public mutating func next() async -> Message? { nil }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
  }
  public static var messages: Messages { unavailable(); return Messages() }
  @MainActor public func display(in scene: UIWindowScene) throws { unavailable(); throw StoreKitError.unsupported }
}

public enum ExternalPurchaseCustomLink: Sendable {
  public enum NoticeType: Int, Sendable { case browser, withinApp }
  public enum NoticeResult: Equatable, Sendable { case cancelled, continued }
  public struct Token: Hashable, Sendable { public let value: String }
  public static var isEligible: Bool { get async { unavailable(); return false } }
  public static func token(for type: String) async throws -> Token? { unavailable(); throw StoreKitError.unsupported }
  public static func showNotice(type: NoticeType) async throws -> NoticeResult { unavailable(); throw StoreKitError.unsupported }
}

extension Transaction {
  public enum RefundRequestError: LocalizedError {
    case duplicateRequest, ineligible, failed
    public var errorDescription: String? {
      switch self {
      case .duplicateRequest: return "A refund was requested already."
      case .ineligible: return "This purchase cannot be refunded."
      case .failed: return "The request failed."
      }
    }
  }
  public struct Offer: Hashable, Sendable {
    public struct PaymentMode: RawRepresentable, Hashable, Sendable {
      public let rawValue: String
      public init(rawValue: String) { self.rawValue = rawValue }
      public static let freeTrial = Self(rawValue: "FREE_TRIAL")
    }
    public let paymentMode: PaymentMode?
    public let type: OfferType
  }
}

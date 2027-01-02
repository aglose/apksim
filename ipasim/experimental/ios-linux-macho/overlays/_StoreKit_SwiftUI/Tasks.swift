// StoreKit's tasks, sheets and actions for views, on a device without an App Store: products are unavailable, nobody is entitled to anything.
import Foundation
@_exported import StoreKit
import SwiftUI
import UIKit

@_silgen_name("apx_gap") private func apxGap(_ what: UnsafePointer<CChar>)
func gap(_ what: String) { apxGap("StoreKit in SwiftUI: " + what) }

extension Product {
    public enum TaskState: Sendable {
        case loading, unavailable, success(Product), failure(any Error)
        public var product: Product? { if case .success(let p) = self { return p }; return nil }
    }
    public enum CollectionTaskState: Sendable {
        case loading, success([Product], unavailable: [Product.ID]), failure(any Error)
        public var products: [Product]? { if case .success(let p, _) = self { return p }; return nil }
    }
    public struct SubscriptionRelationship: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let upgrade = Self(rawValue: 1)
        public static let downgrade = Self(rawValue: 2)
        public static let crossgrade = Self(rawValue: 4)
        public static let current = Self(rawValue: 8)
        public static let all: Self = [.upgrade, .downgrade, .crossgrade, .current]
    }
}
public enum EntitlementTaskState<Value> {
    case loading, failure(any Error), success(Value)
    public var value: Value? { if case .success(let v) = self { return v }; return nil }
    public func map<T>(_ f: (Value) throws -> T) rethrows -> EntitlementTaskState<T> {
        switch self { case .loading: return .loading; case .failure(let e): return .failure(e); case .success(let v): return .success(try f(v)) }
    }
    public func map<T>(_ f: (Value) async throws -> T) async rethrows -> EntitlementTaskState<T> {
        switch self { case .loading: return .loading; case .failure(let e): return .failure(e); case .success(let v): return .success(try await f(v)) }
    }
    public func flatMap<T>(_ f: (Value) throws -> EntitlementTaskState<T>) rethrows -> EntitlementTaskState<T> {
        switch self { case .loading: return .loading; case .failure(let e): return .failure(e); case .success(let v): return try f(v) }
    }
    public func flatMap<T>(_ f: (Value) async throws -> EntitlementTaskState<T>) async rethrows -> EntitlementTaskState<T> {
        switch self { case .loading: return .loading; case .failure(let e): return .failure(e); case .success(let v): return try await f(v) }
    }
}
extension EntitlementTaskState: Sendable where Value: Sendable {}
extension EntitlementTaskState where Value == VerificationResult<StoreKit.Transaction>? {
    public var transaction: Value { value ?? nil }
}

extension View {
    nonisolated public func storeProductTask(for id: Product.ID, priority: TaskPriority = .medium, action: @escaping (Product.TaskState) async -> ()) -> some View {
        task(id: id, priority: priority) {
            await action(.loading)
            do {
                let found = try await Product.products(for: [id]).first
                await action(found.map { .success($0) } ?? .unavailable)
            } catch { await action(.failure(error)) }
        }
    }
    nonisolated public func storeProductsTask(for ids: some Collection<String> & Equatable & Sendable, priority: TaskPriority = .medium, action: @escaping (Product.CollectionTaskState) async -> ()) -> some View {
        task(id: ids, priority: priority) {
            await action(.loading)
            do {
                let found = try await Product.products(for: ids), names = Set(found.map(\.id))
                await action(.success(found, unavailable: ids.filter { !names.contains($0) }))
            } catch { await action(.failure(error)) }
        }
    }
    nonisolated public func currentEntitlementTask(for productID: String, priority: TaskPriority = .medium,
                                                   action: @escaping (EntitlementTaskState<VerificationResult<StoreKit.Transaction>?>) async -> ()) -> some View {
        task(id: productID, priority: priority) {
            await action(.loading)
            await action(.success(await StoreKit.Transaction.currentEntitlement(for: productID)))
        }
    }
    nonisolated public func subscriptionStatusTask(for groupID: String, priority: TaskPriority = .medium,
                                                   action: @escaping (EntitlementTaskState<[Product.SubscriptionInfo.Status]>) async -> ()) -> some View {
        task(id: groupID, priority: priority) {
            await action(.loading)
            do { await action(.success(try await Product.SubscriptionInfo.status(for: groupID))) } catch { await action(.failure(error)) }
        }
    }

    // No purchase starts here, so nothing calls these, and no product asks for its options.
    nonisolated public func onInAppPurchaseStart(perform action: ((Product) async -> ())?) -> some View { self }
    nonisolated public func onInAppPurchaseCompletion(perform action: ((Product, Result<Product.PurchaseResult, any Error>) async -> ())?) -> some View { self }
    nonisolated public func inAppPurchaseOptions(_ options: ((Product) async -> Set<Product.PurchaseOption>)?) -> some View { self }

    nonisolated public func manageSubscriptionsSheet(isPresented: Binding<Bool>) -> some View { refused(isPresented, "manageSubscriptionsSheet") {} }
    nonisolated public func manageSubscriptionsSheet(isPresented: Binding<Bool>, subscriptionGroupID: String) -> some View { refused(isPresented, "manageSubscriptionsSheet") {} }
    nonisolated public func offerCodeRedemption(isPresented: Binding<Bool>, onCompletion: @escaping @MainActor (Result<Void, any Error>) -> Void = { _ in }) -> some View {
        refused(isPresented, "offerCodeRedemption") { onCompletion(.failure(StoreKitError.unsupported)) }
    }
    @preconcurrency nonisolated public func refundRequestSheet(for transactionID: StoreKit.Transaction.ID, isPresented: Binding<Bool>,
        onDismiss: (@MainActor (Result<StoreKit.Transaction.RefundRequestStatus, StoreKit.Transaction.RefundRequestError>) -> ())? = nil) -> some View {
        refused(isPresented, "refundRequestSheet") { onDismiss?(.failure(.failed)) }
    }
    /// The store's sheets do not open: the binding goes back to false, as when somebody closes them.
    nonisolated private func refused(_ on: Binding<Bool>, _ name: String, _ answer: @escaping @MainActor () -> Void) -> some View {
        task(id: on.wrappedValue) { @MainActor in
            if !on.wrappedValue { return }
            gap(name)
            on.wrappedValue = false
            answer()
        }
    }
}

@MainActor @preconcurrency public struct PurchaseAction {
    nonisolated init() {}
    @discardableResult
    public func callAsFunction(_ product: Product, options: Set<Product.PurchaseOption> = []) async throws -> Product.PurchaseResult { try await product.purchase(options: options) }
}
private struct PurchaseKey: EnvironmentKey { static let defaultValue = PurchaseAction() }
extension EnvironmentValues {
    @MainActor @preconcurrency public var purchase: PurchaseAction { self[PurchaseKey.self] }
}

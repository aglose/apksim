// `\.requestReview`: asks StoreKit, which has no store to ask here and says so.
import StoreKit
import SwiftUI
import UIKit

public struct RequestReviewAction: Sendable {
    @MainActor @preconcurrency public func callAsFunction() {
        if let s = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first { SKStoreReviewController.requestReview(in: s) } else { SKStoreReviewController.requestReview() }
    }
}
extension EnvironmentValues { public var requestReview: RequestReviewAction { RequestReviewAction() } }

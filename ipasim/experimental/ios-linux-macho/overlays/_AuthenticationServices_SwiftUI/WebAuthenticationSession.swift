// Signing in on a web page, from the environment.
@_exported import AuthenticationServices
import Foundation
import SwiftUI

@MainActor public struct WebAuthenticationSession {
    public struct BrowserSession: Sendable {
        let isEphemeral: Bool
        public static var ephemeral: BrowserSession { BrowserSession(isEphemeral: true) }
        public static var shared: BrowserSession { BrowserSession(isEphemeral: false) }
    }
    nonisolated init() {}

    @MainActor public func authenticate(using url: URL, callbackURLScheme: String, preferredBrowserSession: BrowserSession? = nil) async throws -> URL {
        try await run(preferredBrowserSession) { ASWebAuthenticationSession(url: url, callbackURLScheme: callbackURLScheme, completionHandler: $0) }
    }
    @MainActor public func authenticate(using url: URL, callback: ASWebAuthenticationSession.Callback, preferredBrowserSession: BrowserSession? = nil,
                                        additionalHeaderFields: [String: String]) async throws -> URL {
        try await run(preferredBrowserSession) {
            let session = ASWebAuthenticationSession(url: url, callback: callback, completionHandler: $0)
            session.additionalHeaderFields = additionalHeaderFields
            return session
        }
    }

    /// Cancelling the task ends the session, as documented.
    private func run(_ browser: BrowserSession?, _ make: (@escaping (URL?, (any Error)?) -> Void) -> ASWebAuthenticationSession) async throws -> URL {
        let running = Running()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<URL, any Error>) in
                var answered = false
                let session = make { url, error in
                    if answered { return }
                    answered = true
                    if let url { k.resume(returning: url) } else { k.resume(throwing: error ?? ASWebAuthenticationSessionError(.canceledLogin)) }
                }
                session.prefersEphemeralWebBrowserSession = browser?.isEphemeral ?? false
                session.presentationContextProvider = running
                running.session = session
                if !session.start(), !answered { answered = true; k.resume(throwing: ASWebAuthenticationSessionError(.presentationContextInvalid)) }
            }
        } onCancel: { Task { @MainActor in running.session?.cancel() } }
    }
    @MainActor private final class Running: NSObject, ASWebAuthenticationPresentationContextProviding {
        var session: ASWebAuthenticationSession?
        nonisolated override init() {}
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            return windows.first { $0.isKeyWindow } ?? windows.first ?? UIWindow()
        }
    }
}
private struct SessionKey: EnvironmentKey { static let defaultValue = WebAuthenticationSession() }
extension EnvironmentValues {
    public var webAuthenticationSession: WebAuthenticationSession { self[SessionKey.self] }
}

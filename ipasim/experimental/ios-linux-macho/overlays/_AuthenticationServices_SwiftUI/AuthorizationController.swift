// `authorizationController` of the environment: requests for passkeys, passwords and accounts, one at a time, as an async function.
import AuthenticationServices
import SwiftUI
import UIKit

public enum ASAuthorizationResult: @unchecked Sendable {
    case password(ASPasswordCredential), appleID(ASAuthorizationAppleIDCredential)
    case passkeyAssertion(ASAuthorizationPlatformPublicKeyCredentialAssertion), passkeyRegistration(ASAuthorizationPlatformPublicKeyCredentialRegistration)
    case securityKeyAssertion(ASAuthorizationSecurityKeyPublicKeyCredentialAssertion), securityKeyRegistration(ASAuthorizationSecurityKeyPublicKeyCredentialRegistration)
    init(_ credential: Any) throws {
        switch credential {
        case let c as ASPasswordCredential: self = .password(c)
        case let c as ASAuthorizationAppleIDCredential: self = .appleID(c)
        case let c as ASAuthorizationPlatformPublicKeyCredentialAssertion: self = .passkeyAssertion(c)
        case let c as ASAuthorizationPlatformPublicKeyCredentialRegistration: self = .passkeyRegistration(c)
        case let c as ASAuthorizationSecurityKeyPublicKeyCredentialAssertion: self = .securityKeyAssertion(c)
        case let c as ASAuthorizationSecurityKeyPublicKeyCredentialRegistration: self = .securityKeyRegistration(c)
        default: throw ASAuthorizationError(.invalidResponse)
        }
    }
}
@MainActor private final class Request: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private let controller: ASAuthorizationController
    private var done: CheckedContinuation<Any, any Error>?, keeps: Request?
    init(_ r: [ASAuthorizationRequest]) { controller = ASAuthorizationController(authorizationRequests: r) }
    func run(_ start: (ASAuthorizationController) -> Void) async throws -> ASAuthorizationResult {
        let credential: Any = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                done = c; keeps = self
                controller.delegate = self
                controller.presentationContextProvider = self
                start(controller)
                if Task.isCancelled { controller.cancel() }
            }
        } onCancel: { Task { @MainActor in self.controller.cancel() } }
        return try ASAuthorizationResult(credential)
    }
    private func end(_ r: Result<Any, any Error>) { done?.resume(with: r); done = nil; keeps = nil }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first { $0.isKeyWindow } ?? windows.first ?? UIWindow()
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) { end(.success(authorization.credential)) }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) { end(.failure(error)) }
}
public struct AuthorizationController: Sendable {
    @MainActor public func performRequest(_ request: ASAuthorizationRequest, options: ASAuthorizationController.RequestOptions? = nil) async throws -> ASAuthorizationResult {
        try await performRequests([request], options: options)
    }
    @MainActor public func performRequests(_ requests: [ASAuthorizationRequest], options: ASAuthorizationController.RequestOptions? = nil) async throws -> ASAuthorizationResult {
        try await Request(requests).run { $0.performRequests(options: options ?? []) }
    }
    @MainActor public func performAutoFillAssistedRequest(_ request: ASAuthorizationRequest) async throws -> ASAuthorizationResult { try await performAutoFillAssistedRequests([request]) }
    @MainActor public func performAutoFillAssistedRequests(_ requests: [ASAuthorizationRequest]) async throws -> ASAuthorizationResult {
        try await Request(requests).run { $0.performAutoFillAssistedRequests() }
    }
}
private struct ControllerKey: EnvironmentKey { static let defaultValue = AuthorizationController() }
extension EnvironmentValues { public var authorizationController: AuthorizationController { self[ControllerKey.self] } }

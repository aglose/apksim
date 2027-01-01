// Sign in with Apple. Nobody is signed in on this device, so the completion gets the error that ASAuthorizationController reports.
import AuthenticationServices
import SwiftUI
import UIKit

@MainActor @preconcurrency public struct SignInWithAppleButton: View {
    public struct Label: Sendable {
        let type: Int
        public static let signIn = Label(type: 0), `continue` = Label(type: 1), signUp = Label(type: 2)
    }
    public struct Style: Sendable {
        let style: Int
        public static let black = Style(style: 2), white = Style(style: 0), whiteOutline = Style(style: 1)
    }
    private let label: Label, onRequest: (ASAuthorizationAppleIDRequest) -> Void, onCompletion: (Result<ASAuthorization, any Error>) -> Void
    @Environment(\.appleButtonStyle) private var style
    nonisolated public init(_ label: Label = .signIn, onRequest: @escaping (ASAuthorizationAppleIDRequest) -> Void,
                            onCompletion: @escaping (Result<ASAuthorization, any Error>) -> Void) {
        self.label = label; self.onRequest = onRequest; self.onCompletion = onCompletion
    }
    public var body: some View { Control(label: label, style: style, onRequest: onRequest, onCompletion: onCompletion).id([label.type, style.style]) }
}

private struct Control: UIViewRepresentable {
    let label: SignInWithAppleButton.Label, style: SignInWithAppleButton.Style
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void, onCompletion: (Result<ASAuthorization, any Error>) -> Void

    @MainActor final class Coordinator: NSObject, ASAuthorizationControllerDelegate {
        var control: Control, running: ASAuthorizationController?
        init(_ c: Control) { control = c }
        @objc func press() {
            let request = ASAuthorizationAppleIDProvider().createRequest()
            control.onRequest(request)
            let c = ASAuthorizationController(authorizationRequests: [request])
            c.delegate = self
            running = c
            c.performRequests()
        }
        func authorizationController(controller c: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) { running = nil; control.onCompletion(.success(authorization)) }
        func authorizationController(controller c: ASAuthorizationController, didCompleteWithError error: any Error) { running = nil; control.onCompletion(.failure(error)) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let b = ASAuthorizationAppleIDButton(authorizationButtonType: .init(rawValue: label.type)!, authorizationButtonStyle: .init(rawValue: style.style)!)
        b.addTarget(context.coordinator, action: #selector(Coordinator.press), for: .touchUpInside)
        return b
    }
    func updateUIView(_ b: ASAuthorizationAppleIDButton, context: Context) { context.coordinator.control = self }
    // UNDOCUMENTED: it takes all the room it is offered, so that apps give it a height.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: uiView.intrinsicContentSize)
    }
}

private struct StyleKey: EnvironmentKey { static let defaultValue = SignInWithAppleButton.Style.black }
extension EnvironmentValues { fileprivate var appleButtonStyle: SignInWithAppleButton.Style { get { self[StyleKey.self] } set { self[StyleKey.self] = newValue } } }
extension View {
    nonisolated public func signInWithAppleButtonStyle(_ style: SignInWithAppleButton.Style) -> some View { environment(\.appleButtonStyle, style) }
}

// Registers and signs in with passkeys and a security key. What comes back is printed, for the relying party that check.py plays.
import AuthenticationServices
import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    window!.rootViewController = Screen()
    window!.makeKeyAndVisible()
    return true
  }
}

final class Screen: UIViewController, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
  let stack = UIStackView(), status = UILabel()
  let platform = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com")
  let key = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com")
  let challenge = Data((0..<33).map { UInt8(truncatingIfNeeded: $0 * 7 + 0xf0) })
  var last = Data(), controller: ASAuthorizationController?

  func button(_ title: String, _ options: ASAuthorizationController.RequestOptions = [], _ requests: @escaping () -> [ASAuthorizationRequest]) {
    let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in
      self.status.text = "waiting"
      let c = ASAuthorizationController(authorizationRequests: requests())
      c.delegate = self
      c.presentationContextProvider = self
      self.controller = c
      c.performRequests(options: options)
    })
    b.contentHorizontalAlignment = .leading
    stack.addArrangedSubview(b)
  }
  func new(_ name: String, _ user: String) -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest {
    platform.createCredentialRegistrationRequest(challenge: challenge, name: name, userID: Data(user.utf8))
  }
  func newKey(_ algorithm: ASCOSEAlgorithmIdentifier = .ES256) -> ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest {
    let r = key.createCredentialRegistrationRequest(challenge: challenge, displayName: "Key", name: "key@example.com", userID: Data("k".utf8))
    r.credentialParameters = [ASAuthorizationPublicKeyCredentialParameters(algorithm: algorithm)]
    r.userVerificationPreference = .discouraged
    return r
  }
  override func viewDidLoad() {
    view.backgroundColor = .systemBackground
    stack.axis = .vertical
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                                 stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)])
    stack.addArrangedSubview(status)
    status.text = "nothing"
    button("Register Ada") { [self.new("ada@example.com", "1")] }
    button("Register Ben") { [self.new("ben@example.com", "2")] }
    button("Register excluded") {
      let r = self.new("cy@example.com", "3")
      r.excludedCredentials = [.init(credentialID: self.last)]
      return [r]
    }
    button("Sign in") { [self.platform.createCredentialAssertionRequest(challenge: self.challenge), ASAuthorizationPasswordProvider().createRequest()] }
    button("Sign in as last") {
      let r = self.platform.createCredentialAssertionRequest(challenge: self.challenge)
      r.allowedCredentials = [ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: self.last)]
      return [r]
    }
    button("Sign in elsewhere") { [ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.org").createCredentialAssertionRequest(challenge: self.challenge)] }
    button("Quiet elsewhere", .preferImmediatelyAvailableCredentials) {
      [ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.org").createCredentialAssertionRequest(challenge: self.challenge)]
    }
    button("Register key") { [self.newKey()] }
    button("Register odd key") { [self.newKey(ASCOSEAlgorithmIdentifier(rawValue: -257))] }
    button("Sign in with key") {
      let r = self.key.createCredentialAssertionRequest(challenge: self.challenge)
      r.allowedCredentials = [.init(credentialID: self.last, transports: [.usb])]
      return [r]
    }
    button("Any key") { [self.key.createCredentialAssertionRequest(challenge: self.challenge)] }
    button("Withdrawn") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.controller?.cancel() }
      return [self.platform.createCredentialAssertionRequest(challenge: self.challenge)]
    }
  }
  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { view.window! }
  func say(_ kind: String, _ parts: Data...) { print("GOT \(kind) " + parts.map { $0.base64EncodedString() }.joined(separator: " ")); fflush(stdout) }
  func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
    switch authorization.credential {
    case let c as ASAuthorizationPublicKeyCredentialRegistration:
      last = c.credentialID
      say(c is ASAuthorizationPlatformPublicKeyCredentialRegistration ? "passkey" : "key", c.credentialID, c.rawClientDataJSON, c.rawAttestationObject ?? Data())
      status.text = "registered"
    case let c as ASAuthorizationPublicKeyCredentialAssertion:
      say(c is ASAuthorizationPlatformPublicKeyCredentialAssertion ? "assertion" : "key-assertion", c.credentialID, c.rawClientDataJSON, c.rawAuthenticatorData, c.signature)
      status.text = "signed in as \(String(decoding: c.userID, as: UTF8.self))"
    default: status.text = "?"
    }
  }
  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    status.text = (error as? ASAuthorizationError).map { "refused \($0.code.rawValue)\($0.code == .canceled ? " cancelled" : "")" } ?? "\(error)"
  }
}

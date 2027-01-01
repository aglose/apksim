@_exported import UIKit
import Foundation

/// A scene that an app wants to have, new or one that it has had.
public struct UISceneSessionActivationRequest: Hashable, Sendable {
  public let role: UISceneSession.Role
  public let session: UISceneSession?
  public var userActivity: NSUserActivity?
  public var options: UIScene.ActivationRequestOptions?

  public init(role: UISceneSession.Role = .windowApplication, userActivity: NSUserActivity? = nil, options: UIScene.ActivationRequestOptions? = nil) {
    self.role = role
    session = nil
    self.userActivity = userActivity
    self.options = options
  }
  public init(session: UISceneSession, userActivity: NSUserActivity? = nil, options: UIScene.ActivationRequestOptions? = nil) {
    role = session.role
    self.session = session
    self.userActivity = userActivity
    self.options = options
  }
}

extension UIApplication {
  @nonobjc public func activateSceneSession(for request: UISceneSessionActivationRequest, errorHandler: ((Error) -> Void)? = nil) {
    requestSceneSessionActivation(request.session, userActivity: request.userActivity, options: request.options, errorHandler: errorHandler)
  }
}

/// Where a new window goes. There is one window, so that none of them has an effect.
public protocol UIWindowScenePlacement: Hashable {
  var _apxPlacement: __UIWindowScenePlacement { get }
}
public struct UIWindowSceneStandardPlacement: UIWindowScenePlacement {
  public var _apxPlacement: __UIWindowScenePlacement { __UIWindowSceneStandardPlacement.standard() }
}
public struct UIWindowSceneProminentPlacement: UIWindowScenePlacement {
  public var _apxPlacement: __UIWindowScenePlacement { __UIWindowSceneProminentPlacement.prominent() }
}
public struct UIWindowScenePushPlacement: UIWindowScenePlacement {
  let session: UISceneSession
  public var _apxPlacement: __UIWindowScenePlacement { __UIWindowScenePushPlacement(targetingSceneSession: session) }
}
public struct UIWindowSceneReplacePlacement: UIWindowScenePlacement {
  let session: UISceneSession
  public var _apxPlacement: __UIWindowScenePlacement { __UIWindowSceneReplacePlacement(toReplace: session) }
}
extension UIWindowScenePlacement where Self == UIWindowSceneStandardPlacement { public static func standard() -> Self { Self() } }
extension UIWindowScenePlacement where Self == UIWindowSceneProminentPlacement { public static func prominent() -> Self { Self() } }
extension UIWindowScenePlacement where Self == UIWindowScenePushPlacement {
  public static func push(onto sceneSession: UISceneSession) -> Self { Self(session: sceneSession) }
}
extension UIWindowScenePlacement where Self == UIWindowSceneReplacePlacement {
  public static func replacing(_ sceneSession: UISceneSession) -> Self { Self(session: sceneSession) }
}
extension UIWindowScene.ActivationRequestOptions {
  @MainActor @preconcurrency public var placement: (any UIWindowScenePlacement)? {
    get {
      switch __placement {
      case is __UIWindowSceneProminentPlacement: return UIWindowSceneProminentPlacement()
      case let p as __UIWindowScenePushPlacement: return p._apxSession.map { UIWindowScenePushPlacement(session: $0) }
      case let p as __UIWindowSceneReplacePlacement: return p._apxSession.map { UIWindowSceneReplacePlacement(session: $0) }
      case nil: return nil
      default: return UIWindowSceneStandardPlacement()
      }
    }
    set { __placement = newValue?._apxPlacement }
  }
}
extension UIWindowScene.ActivationConfiguration {
  @MainActor @preconcurrency public convenience init(userActivity: NSUserActivity, options: UIWindowScene.ActivationRequestOptions? = nil, preview: UITargetedPreview? = nil) {
    self.init(__userActivity: userActivity)
    self.options = options
    self.preview = preview
  }
}
extension UIWindowScene.ActivationAction {
  @MainActor @preconcurrency public convenience init(
    title: String? = nil, subtitle: String? = nil, image: UIImage? = nil, identifier: UIAction.Identifier? = nil, discoverabilityTitle: String? = nil,
    attributes: UIMenuElement.Attributes = [], alternate: UIAction? = nil, _ configuration: @escaping UIWindowScene.ActivationAction.ConfigurationProvider
  ) {
    self.init(__identifier: identifier, alternateAction: alternate, configurationProvider: configuration)
    if let title { self.title = title }
    self.subtitle = subtitle
    self.image = image
    self.discoverabilityTitle = discoverabilityTitle
    self.attributes = attributes
  }
}
extension UIWindowScene.ActivationInteraction {
  @MainActor @preconcurrency public convenience init(
    _ configurationProvider: @escaping UIWindowScene.ActivationInteraction.ConfigurationProvider, errorHandler: @escaping (Error) -> Void
  ) { self.init(configurationProvider: configurationProvider, errorHandler: errorHandler) }
}
extension UIWindowScene.GeometryPreferences.Vision {
  @MainActor @preconcurrency public convenience init(
    size: CGSize? = nil, minimumSize: CGSize? = nil, maximumSize: CGSize? = nil, resizingRestrictions: UIWindowScene.ResizingRestrictions? = nil
  ) {
    self.init()
    self.size = size
    self.minimumSize = minimumSize
    self.maximumSize = maximumSize
    self.resizingRestrictions = resizingRestrictions
  }
  @MainActor @preconcurrency public var size: CGSize? { get { given(__size) } set { __size = newValue ?? .zero } }
  @MainActor @preconcurrency public var minimumSize: CGSize? { get { given(__minimumSize) } set { __minimumSize = newValue ?? .zero } }
  @MainActor @preconcurrency public var maximumSize: CGSize? { get { given(__maximumSize) } set { __maximumSize = newValue ?? .zero } }
  @MainActor @preconcurrency public var resizingRestrictions: UIWindowScene.ResizingRestrictions? {
    get { __resizingRestrictions == .unspecified ? nil : __resizingRestrictions }
    set { __resizingRestrictions = newValue ?? .unspecified }
  }
  private func given(_ size: CGSize) -> CGSize? { size == .zero ? nil : size }
}
